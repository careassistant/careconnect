# frozen_string_literal: true

require "active_support/core_ext/integer/time"

Rails.application.configure do
  # Settings specified here will take precedence over those in config/application.rb.

  # Code is not reloaded between requests.
  config.enable_reloading = false

  # Eager load code on boot for better performance and memory savings (ignored by Rake tasks).
  config.eager_load = true

  # Full error reports are disabled.
  config.consider_all_requests_local = false

  # Turn on fragment caching in view templates.
  config.action_controller.perform_caching = true

  # Cache assets for far-future expiry since they are all digest stamped.
  config.public_file_server.headers = {"cache-control" => "public, max-age=#{1.year.to_i}"}

  # Enable serving of images, stylesheets, and JavaScripts from an asset server.
  config.asset_host = "https://cdn.helloassistant.care"

  # Store uploaded files on the local file system (see config/storage.yml for options).
  config.active_storage.service = :local

  # Assume all access to the app is happening through a SSL-terminating reverse proxy.
  config.assume_ssl = true

  # Force all access to the app over SSL, use Strict-Transport-Security, and use secure cookies.
  config.force_ssl = ENV["RAILS_DISABLE_SSL"].blank?

  # Skip http-to-https redirect for the default health check endpoint.
  # config.ssl_options = { redirect: { exclude: ->(request) { request.path == "/up" } } }

  # Log to STDOUT with the current request id as a default log tag.
  config.log_tags  = {
    request_id: :request_id,
    remote_ip: :remote_ip,
    tenant: ->(_request) { Apartment::Tenant.current },
    release_version: ->(_request) { ENV.fetch("RELEASE_VERSION", "devel") }
  }
  # config.logger   = ActiveSupport::TaggedLogging.logger($stdout)

  # Change to "debug" to log everything (including potentially personally-identifiable information!)
  config.log_level = :debug # ENV.fetch("RAILS_LOG_LEVEL", "info")

  # Prevent health checks from clogging up the logs.
  config.silence_healthcheck_path = "/up"

  # Don't log any deprecations.
  config.active_support.report_deprecations = false

  # Replace the default in-process memory cache store with a durable alternative.
  config.cache_store =
    :redis_cache_store,
    {
      url: ENV.fetch("REDIS_URL") do
        Rails.application.credentials.redis.cache_url!
      end,
      expires_in: 90.minutes
    }

  # Replace the default in-process and non-durable queuing backend for Active Job.
  # config.active_job.queue_adapter = :solid_queue
  # config.solid_queue.connects_to = {database: {writing: :queue}}

  # Set host to be used by links generated in mailer templates.
  config.action_mailer.default_url_options   = {host: "helloassistant.care"}
  config.action_mailer.raise_delivery_errors = false # WARN: we don't deliver email on production
  config.action_mailer.delivery_method       = :smtp
  # config.action_mailer.smtp_settings = {
  #   address: "care_connect-mailpit",
  #   port: 1025
  # }

  # Enable locale fallbacks for I18n (makes lookups for any locale fall back to
  # the I18n.default_locale when a translation cannot be found).
  config.i18n.fallbacks = true

  # Do not dump schema after migrations.
  config.active_record.dump_schema_after_migration = false

  # Only use :id for inspections in production.
  config.active_record.attributes_for_inspect = [:id]

  # Enable DNS rebinding protection and other `Host` header attacks.
  # config.hosts = [
  #   "example.com",     # Allow requests from example.com
  #   /.*\.example\.com/ # Allow requests from subdomains like `www.example.com`
  # ]
  #
  # Skip DNS rebinding protection for the default health check endpoint.
  # config.host_authorization = { exclude: ->(request) { request.path == "/up" } }

  config.active_job.queue_adapter = :good_job
  config.good_job.execution_mode  = :async # :external

  # NOTE: semantic logging config
  config.semantic_logger.backtrace_level         = :error
  config.rails_semantic_logger.add_file_appender = false
  config.rails_semantic_logger.format            = :one_line

  $stdout.sync = true
  config.semantic_logger.add_appender(
    io: $stdout,
    formatter: config.rails_semantic_logger.format
  )

  # NOTE: disable Link header
  config.action_view.preload_links_header = false
end
