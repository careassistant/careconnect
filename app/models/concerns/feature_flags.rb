# frozen_string_literal: true

module FeatureFlags

  extend ActiveSupport::Concern

  included do
    def feature_flags
      Client.new(record: self)
    end
  end

  class Client < ApplicationBase
    option :record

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

    [:fetch_boolean_value, :fetch_string_value, :fetch_number_value].each do |method|
      define_method(method) do |key:, default: nil|
        client.fetch_boolean_value(
          flag_key: key,
          default_value: default,
          evaluation_context: context
        )
      end
    end

    def max_future_date
      fetch_number_value(key: 'max_future_date_months', default: 1).month.from_now
    end

    def client
      @client ||= OpenFeature::SDK.build_client(evaluation_context: context)
    end

    def context
      OpenFeature::SDK::EvaluationContext.new("record" => record.hash)
    end
  end
end
