# frozen_string_literal: true

GoodJob.active_record_parent_class = "ApplicationRecord"

# WARN: Rails application Good Job configuration
Rails.application.configure do
  config.active_job.queue_adapter              = :good_job
  # Configure options individually...
  config.good_job.preserve_job_records         = true
  config.good_job.retry_on_unhandled_error     = false
  config.good_job.on_thread_error              = ->(exception) { Rails.error.report(exception) }
  config.good_job.execution_mode               = :async
  config.good_job.queues                       = "*"
  config.good_job.max_threads                  = 5
  config.good_job.poll_interval                = 30 # seconds
  config.good_job.shutdown_timeout             = 25 # seconds
  config.good_job.enable_cron                  = true
  config.good_job.cron_graceful_restart_period = 5.minutes
  config.good_job.dashboard_default_locale     = :en
  config.good_job.queue_select_limit           = 1000 # INFO: https://github.com/bensheldon/good_job?tab=readme-ov-file#queue-performance-with-queue-select-limit
  config.good_job.logger                       = Rails.logger

  config.good_job.cron = {
    daily_guarantee_sweep: {
      class: "Commerce::DailyGuaranteeSweepJob",
      cron: "0 * * * *",
      queue: "cron"
    },
    cashier_auto_close: {
      class: "Commerce::CashierAutoCloseJob",
      cron: "0 * * * *",
      queue: "cron"
    },
    expire_schedules: {
      class: "Calendar::ExpireSchedulesJob",
      cron: "0 16 * * *",
      queue: "cron"
    },
    reset_receipt_sequences: {
      class: "Commerce::ResetReceiptSequencesJob",
      cron: "0 16 31 12 *",
      queue: "cron"
    },
    re_act_confirmation_ttl_sweep: {
      class: "ReAct::ConfirmationTtlSweeperJob",
      cron: "0 * * * *",
      queue: "cron"
    }
  }
end
