# frozen_string_literal: true

RSpec.configure do |config|
  # database_cleaner.rb's suite-start truncation resets id sequences, but the
  # ReAct run_at fence keys (redis_fence_signal.rb §8.2) live in Redis and
  # outlive the run — a leftover epoch-sized run_at under a recycled chat id
  # makes any ReAct.run with a small test run_at read :superseded and exit
  # before writing anything. Flush them so each suite starts with a clean
  # fence, the same way it starts with clean tables.
  config.before(:suite) do
    redis = ReAct::Infrastructure::Signals::RedisFenceSignal.redis
    keys  = redis.scan_each(match: "re_act:*").to_a
    redis.del(*keys) if keys.any?
  end
end
