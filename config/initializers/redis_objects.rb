require 'connection_pool'
Redis::Objects.redis = ConnectionPool.new(size: 5, timeout: 5) do
  Redis.new(url:ENV.fetch('REDIS_URL') { Rails.application.credentials.redis.objects_url! })
end
