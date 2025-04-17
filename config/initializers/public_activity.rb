PublicActivity::Activity.class_eval do
  attribute :parameters, :jsonb, default: {}
end
