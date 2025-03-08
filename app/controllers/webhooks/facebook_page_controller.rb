# frozen_string_literal: true

module Webhooks
  class FacebookPageController < BaseController

    HUB_MODE = 'subscribe'

    def index
      verify_subscription
        .fmap { render plain: params.require('hub.challenge'), content_type: 'text/plain' }
        .or { head :unauthorized }
    end

    def create

    end

    private
    def verify_subscription
      if params.require('hub.mode') == HUB_MODE && params.require('hub.verify_token') == verification_token
        Success(:granted)
      else
        Failure(:denied)
      end
    end

    def verification_token
      # Rails.application.credentials.dig(:meta, :chatbot_app, :webhooks, :verification_token) || DEFAULT_VERIFICATION_TOKEN
      'HELLO'
    end
  end
end
