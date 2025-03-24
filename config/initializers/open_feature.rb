require "open_feature/sdk"

  # WARN: Problematic
# require "openfeature/go-feature-flag/options"
# require "openfeature/go-feature-flag/options"
# require "openfeature/go-feature-flag/go_feature_flag_provider"

# API Initialization and configuration

OpenFeature::SDK.configure do |config|
  # your provider of choice, which will be used as the default provider
  config.set_provider(OpenFeature::SDK::Provider::InMemoryProvider.new(
    {
      "flag1" => true,
      "flag2" => 1
    }
  ))

  # WARN: Problematic
  # config.set_provider(
  #   OpenFeature::GoFeatureFlag::Provider.new(
  #     options: OpenFeature::GoFeatureFlag::Options.new(endpoint: "http://localhost:1031")
  #   )
  # )
end

# # Create a client
# client = OpenFeature::SDK.build_client
#
# # fetching boolean value feature flag
# bool_value = client.fetch_boolean_value(flag_key: 'boolean_flag', default_value: false)
#
# # a details method is also available for more information about the flag evaluation
# # see `ResolutionDetails` for more info
# bool_details = client.fetch_boolean_details(flag_key: 'boolean_flag', default_value: false) ==
#
# # fetching string value feature flag
# string_value = client.fetch_string_value(flag_key: 'string_flag', default_value: false)
#
# # fetching number value feature flag
# float_value = client.fetch_number_value(flag_key: 'number_value', default_value: 1.0)
# integer_value = client.fetch_number_value(flag_key: 'number_value', default_value: 1)
#
# # get an object value
# object = client.fetch_object_value(flag_key: 'object_value', default_value: JSON.dump({ name: 'object'}))
