# frozen_string_literal: true

module FeatureFlags

  extend ActiveSupport::Concern

  included do
    def feature_flags
      @feature_flags ||= Client.new(features: features || {})
    end
  end

  class Client < ApplicationBase
    option :features

    def max_future_date
      features.fetch('max_future_date', 2).weeks.from_now
    end
  end
end
