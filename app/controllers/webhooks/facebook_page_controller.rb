# frozen_string_literal: true

module Webhooks
  class FacebookPageController < BaseController

    HUB_MODE = 'subscribe'
    VERIFICATION_TOKEN = '@_1P07mn@#QprVXL!k4E3KgDw_J1l80NQk42zN82jG$yMWBYo6ROPAxq950ZoX5O'

    def verify
      verify_subscription
        .fmap { render plain: params.require('hub.challenge'), content_type: 'text/plain' }
        .or { head :unauthorized }
    end

    def assistant
      binding.pry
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
      VERIFICATION_TOKEN
    end
  end
end
