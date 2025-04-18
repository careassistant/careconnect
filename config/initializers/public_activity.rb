# # NOTE: APARTMENT_DISABLE_INIT=true during assets:precompile
# unless ENV.fetch('APARTMENT_DISABLE_INIT', nil).present?
#   binding.pry
#   PublicActivity::Activity.class_eval do
#     attribute :parameters, :jsonb, default: {}
#   end
# end
