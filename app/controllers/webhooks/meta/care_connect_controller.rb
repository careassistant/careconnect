# frozen_string_literal: true

module Webhooks
  module Meta
    # INFO: name of the META FACEBOOK APP
    # -----------------------------------
    class CareConnectController < ApplicationController

      skip_before_action :verify_authenticity_token

      HUB_MODE = "subscribe"

      def show
        verify_subscription
          .fmap { render plain: params.require("hub.challenge"), content_type: "text/plain" }
          .or { head :unauthorized }
      end

      def create
        message = params.require("assistant").permit!.to_h
        MessageDeliveriesJob.receive(message).perform_later
        head :ok
      end

      private

      def verify_subscription
        if params.require("hub.mode") == HUB_MODE && params.require("hub.verify_token") == verification_token
          Success(:granted)
        else
          Failure(:denied)
        end
      end

      def verification_token
        ENV.fetch("CARE_CONNECT_VERIFICATION_TOKEN")
      end
    end
  end
end
