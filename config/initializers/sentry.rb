# frozen_string_literal: true

SemanticLogger.add_appender(appender: :sentry_ruby)
Sentry.init do |config|
  config.dsn                = ENV.fetch("SENTRY_DSN") { Rails.application.credentials.sentry.dsn! }
  config.breadcrumbs_logger = [:active_support_logger, :http_logger]

  config.enabled_environments = %W[#{ENV.fetch("SENTRY_CURRENT_ENV", "production")}]

  config.excluded_exceptions += %w[
    ActionController::RoutingError
    ActiveRecord::RecordNotFound
    Apartment::TenantNotFound
  ]

  config.release = ["careconnect", ENV.fetch("RELEASE_VERSION", "devel")].join("@")

  # Add data like request headers and IP for users,
  # see https://docs.sentry.io/platforms/ruby/data-management/data-collected/ for more info
  config.send_default_pii = true

  config.before_breadcrumb = lambda do |breadcrumb, _hint|
    return nil if [
      "cache_",
      "render_",
      "instantiation.",
      "service_url.",
      "start_processing."
    ].any? { |category| breadcrumb.category.starts_with?(category) }

    breadcrumb
  end
end
