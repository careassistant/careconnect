RSpec.configure do |config|
  config.around(:each, queue_adapter: :good_job) do |example|
    original = ActiveJob::Base.queue_adapter

    ActiveJob::Base.queue_adapter = :good_job
    example.run
    ActiveJob::Base.queue_adapter = original
  end
end
