# frozen_string_literal: true

require_relative "boot"

require "rails"
# Pick the frameworks you want:
require "active_model/railtie"
require "active_job/railtie"
require "active_record/railtie"
require "active_storage/engine"
require "action_controller/railtie"
require "action_mailer/railtie"
require "action_mailbox/engine"
require "action_text/engine"
require "action_view/railtie"
require "action_cable/engine"
# require "rails/test_unit/railtie"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

# Must be set before railties initialize so ruby_llm.active_record initializer
# picks up the new API (ActsAs) instead of ActsAsLegacy.
RubyLLM.configure { |c| c.use_new_acts_as = true }

module CareConnect
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.0

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    config.autoload_lib(ignore: %w[templates assets tasks])

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    config.time_zone = "Asia/Manila"
    # config.eager_load_paths << Rails.root.join("extras")

    # Don't generate system test files.
    config.generators.system_tests = nil

    # config.autoload_paths += %W[#{config.root}/app/ai]
    config.autoload_paths += Dir[Rails.root.join("app/domains/*/*/")]

    Rails.autoloaders.each do |autoloader|
      autoloader.collapse(Rails.root.glob("app/domains/*/models/*/concerns"))
    end

    config.active_job.queue_adapter = :good_job

    # NOTE: tenant we need to clear host
    config.hosts.clear

    # NOTE: semantic logging config
    config.rails_semantic_logger.quiet_assets      = true
    config.rails_semantic_logger.add_file_appender = false
    config.rails_semantic_logger.console_logger    = false
    config.rails_semantic_logger.semantic          = true

    config.log_level = :debug
    config.log_tags  = {
      request_id: :request_id,
      remote_ip: :remote_ip,
      tenant: ->(_request) { Apartment::Tenant.current },
      release_version: ->(_request) { ENV.fetch("RELEASE_VERSION", "devel") }
    }

    # NOTE: SKIP_PENDING_MIGRATIONS_CHECK=true
    # config.active_record.migration_error = false

    console do
      Rails.logger.level = :error
      SemanticLogger.default_level = :debug
      require_relative "console_chat"
    end

    config.after_initialize do
      Rails.logger.level           = :debug # NOTE: always debug on any environment
      SemanticLogger.default_level = :info # NOTE: this seems to silence good job
    end
  end
end
