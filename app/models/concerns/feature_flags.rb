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
