# frozen_string_literal: true

class ApplicationJob < ActiveJob::Base
  include CurrentAttributesForActiveJob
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

  class << self
    def concurrency_key(*args)
      [
        Apartment::Tenant.current,
        name,
        args
      ].flatten.join("-")
    end
  end

  def audited_current_account(&)
    Audited.audit_class.as_user(Current.account, &)
  end

  module GoodJobHelper
    extend ActiveSupport::Concern

    def reschedule_or_perform_later(...)
      scheduled_job = scheduled_good_job(...)
      if scheduled_job
        scheduled_job.update_columns(scheduled_at: @options[:wait_until])
      else
        perform_later(...)
      end
    end

    def scheduled_good_job(...)
      unfinished_scheduled_good_job.find_by(concurrency_key: @job_class.concurrency_key(...))
    end

    def unfinished_scheduled_good_job
      GoodJob::Job.where(finished_at: nil).where(scheduled_at: Time.zone.now..)
    end
  end
end
