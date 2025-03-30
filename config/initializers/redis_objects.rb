require 'connection_pool'
Redis::Objects.redis = ConnectionPool.new(size: 5, timeout: 5) do
  Redis.new(url:ENV.fetch('REDIS_URL'))
  # Hiredis::Connection.new(url: ENV.fetch('REDIS_URL'))
end
