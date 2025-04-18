# frozen_string_literal: true

class ApplicationJob < ActiveJob::Base
  include Apartment::ActiveJob
  include SemanticLogger::Loggable
  include GoodJob::ActiveJobExtensions::Concurrency
  # Automatically retry jobs that encountered a deadlock
  # retry_on ActiveRecord::Deadlocked

  # Most jobs are safe to ignore if the underlying records are no longer available
  # discard_on ActiveJob::DeserializationError

  # https://guides.rubyonrails.org/active_job_basics.html#callbacks
  # before_perform :switch_apartment_tenant

  JobTimeoutError = Class.new(StandardError)

  around_perform do |_job, block|
    # Timeout jobs after 10 minutes
    Timeout.timeout(10.minutes, JobTimeoutError) do
      block.call
    end
  end
end
