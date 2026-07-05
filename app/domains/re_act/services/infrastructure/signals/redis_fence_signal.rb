# frozen_string_literal: true

module ReAct
  module Infrastructure
    module Signals
      # The run_at fence + user-intent signal over Redis (spec §8.2). The
      # fence handles TAKEOVER (newest run_at wins); the signal handles USER
      # INTENT (pause/halt); one MGET per loop iteration reads both.
      # Key cleanup on terminal states is the Phase 4 sweeper's job.
      class RedisFenceSignal < Domain::Ports::InterruptSignal
        include Dry::Monads[:result]

        SUPERSEDED_MESSAGE = "superseded"

        # Write my run_at only if >= cached (spec §8.2 rule 1) — atomic, so
        # concurrent job starts cannot interleave read-modify-write.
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

          def signal!(root_chat_id, intent)
            redis.set(signal_key(root_chat_id), intent.to_s)
          end

          def clear!(root_chat_id)
            redis.del(run_at_key(root_chat_id), signal_key(root_chat_id))
          end

          def run_at_key(root_chat_id) = "re_act:chat:#{root_chat_id}:run_at"
          def signal_key(root_chat_id) = "re_act:chat:#{root_chat_id}:signal"
        end

        attr_reader :root_chat_id, :run_at

        def initialize(root_chat_id:, run_at:)
          super()
          @root_chat_id = root_chat_id
          @run_at       = run_at.to_f
        end

        def acquire
          won = redis.eval(ACQUIRE_LUA, keys: [self.class.run_at_key(root_chat_id)], argv: [run_at]) == 1
          won ? Success() : Failure[:interrupted, SUPERSEDED_MESSAGE]
        end

        def status
          cached, intent = redis.mget(self.class.run_at_key(root_chat_id), self.class.signal_key(root_chat_id))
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
