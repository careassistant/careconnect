# frozen_string_literal: true

module ReAct
  module Infrastructure
    module Signals
      # The run_at fence + user-intent signal over Redis (spec §8.2). The
      # fence handles TAKEOVER (newest run_at wins); the signal handles USER
      # INTENT (pause/halt); one MGET per loop iteration reads both.
      # Key cleanup on terminal states is the Phase 4 sweeper's job.
      # Keys are tenant-scoped (`re_act:<tenant>:chat:...`): Redis is a
      # single global store but assistant_chats is per-tenant-schema, so a
      # bare chat id collides across organizations without the prefix.
      class RedisFenceSignal < Domain::Ports::InterruptSignal
        include Dry::Monads[:result]

        SUPERSEDED_MESSAGE = Application::EnvelopeBuilder::SUPERSEDED_MESSAGE

        # CAS (compare-and-swap): read the cached run_at and conditionally
        # write mine, as one atomic step (spec §8.2 rule 1). A plain Ruby
        # `GET` then `SET` would let two concurrent job starts both read the
        # old value before either writes — both would think they'd won.
        # Wrapping it in a Lua script means Redis runs the whole
        # read-then-write with no other client's command interleaved, so
        # exactly one `run_at` wins under concurrent delivery.
        ACQUIRE_LUA = <<~LUA
          local current = redis.call('GET', KEYS[1])
          if current and tonumber(current) > tonumber(ARGV[1]) then return 0 end
          redis.call('SET', KEYS[1], ARGV[1])
          return 1
        LUA

        class << self
          attr_writer :redis

          def redis
            @redis ||= Redis.new(url: ENV.fetch("REDIS_URL") { Rails.application.credentials.redis.objects_url! })
          end

          def signal!(root_chat_id, intent, tenant: Apartment::Tenant.current)
            redis.set(signal_key(root_chat_id, tenant:), intent.to_s)
          end

          def clear!(root_chat_id, tenant: Apartment::Tenant.current)
            redis.del(run_at_key(root_chat_id, tenant:), signal_key(root_chat_id, tenant:))
          end

          def run_at_key(root_chat_id, tenant: Apartment::Tenant.current)
            "re_act:#{tenant}:chat:#{root_chat_id}:run_at"
          end

          def signal_key(root_chat_id, tenant: Apartment::Tenant.current)
            "re_act:#{tenant}:chat:#{root_chat_id}:signal"
          end
        end

        attr_reader :root_chat_id, :run_at, :tenant

        def initialize(root_chat_id:, run_at:)
          super()
          @root_chat_id = root_chat_id
          @run_at       = run_at.to_f
          @tenant       = Apartment::Tenant.current
        end

        # The only CAS in this class — the one place actually contending to
        # *become* the winner. `status` below is a plain read (MGET, no
        # write), which is all every other caller needs.
        def acquire
          won = redis.eval(ACQUIRE_LUA, keys: [self.class.run_at_key(root_chat_id, tenant:)], argv: [run_at]) == 1
          won ? Success() : Failure[:interrupted, SUPERSEDED_MESSAGE]
        end

        # Read-only peek — no write, so no race to resolve. Safe to call as
        # often as callers like (every RunAgent loop iteration, plus
        # ReAct.run's own pre-flight check) without affecting who holds the
        # fence.
        def status
          cached, intent = redis.mget(
            self.class.run_at_key(root_chat_id, tenant:), self.class.signal_key(root_chat_id, tenant:)
          )
          return :superseded if cached && cached.to_f > run_at

          case intent
          when "halt" then :halt
          when "pause" then :pause
          else :run
          end
        end

        private

        def redis = self.class.redis
      end
    end
  end
end
