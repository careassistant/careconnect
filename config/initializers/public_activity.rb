if defined?(Rails::Server).nil? && Rails.env.production?
  PublicActivity.enabled = false
else
  PublicActivity::Activity.class_eval do
    attribute :parameters, :jsonb, default: {}
  end
end
