# frozen_string_literal: true

module Webhooks
  module Messenger
    class AssistantController < BaseController
      skip_before_action :verify_authenticity_token
      before_action :validation_hub_signature, only: [:create]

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

      def validation_hub_signature
        # INFO: authenticate post message here
        head :unauthorized unless MessengerAssistant::FacebookPage.new.valid_hub_signature?(request)
      end

      def verify_subscription
        if params.require("hub.mode") == HUB_MODE && params.require("hub.verify_token") == verification_token
          Success(:granted)
        else
          Failure(:denied)
        end
      end

      def verification_token
        ENV.fetch("MESSENGER_ASSISTANT_VERIFICATION_TOKEN") { Rails.application.credentials.messenger_assistant.verification_token! }
      end
    end
  end
end
