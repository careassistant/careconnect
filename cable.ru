# frozen_string_literal: true

ENV["RAILS_ENV"] ||= "development"

require_relative "config/boot"

require "rails"
require "action_controller/railtie"
require "action_view/railtie"
require "action_cable/engine"
require "active_record/railtie"

# Load the cable engine
require_relative "engines/cable/lib/cable"

module CareConnect
  class CableApp < Rails::Application
    config.eager_load = (ENV["RAILS_ENV"] == "production")
    config.secret_key_base = ENV.fetch("SECRET_KEY_BASE") { SecureRandom.hex(64) }

    # solid_cable config applied by Cable::Engine initializer (engines/cable/config/cable.yml)
    config.action_cable.mount_path = nil # mounted manually in engine routes

    # Skip all main app initializers
    config.paths["config/initializers"] = []
    config.paths["config/environments"] << "config/environments/#{Rails.env}.rb"

    config.log_level = :info
    config.logger = Logger.new($stdout)
  end
end

CareConnect::CableApp.initialize!

CareConnect::CableApp.routes.draw do
  mount Cable::Engine => "/"
end

run CareConnect::CableApp
