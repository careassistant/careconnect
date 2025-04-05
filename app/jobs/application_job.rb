# frozen_string_literal: true

class ApplicationJob < ActiveJob::Base
  include Apartment::ActiveJob
  include SemanticLogger::Loggable
  # Automatically retry jobs that encountered a deadlock
  # retry_on ActiveRecord::Deadlocked

  # Most jobs are safe to ignore if the underlying records are no longer available
  # discard_on ActiveJob::DeserializationError

  # https://guides.rubyonrails.org/active_job_basics.html#callbacks
  # before_perform :switch_apartment_tenant
end
