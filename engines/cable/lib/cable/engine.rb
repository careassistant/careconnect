# frozen_string_literal: true

module Cable
  class Engine < ::Rails::Engine
    isolate_namespace Cable

    initializer "cable.action_cable_connection" do
      ActiveSupport.on_load(:action_cable) do
        ActionCable::Server::Base.config.connection_class = -> { Cable::ApplicationCable::Connection }
      end
    end

    initializer "cable.action_cable_config", before: :run_prepare_callbacks do |app|
      cable_config_path = Engine.root.join("config", "cable.yml")
      next unless cable_config_path.exist?

      env_config = YAML.safe_load(ERB.new(cable_config_path.read).result, aliases: true)[Rails.env]
      next unless env_config

      app.config.action_cable.cable = env_config.deep_symbolize_keys
    end
  end
end
