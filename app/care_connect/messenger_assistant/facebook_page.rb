# frozen_string_literal: true

module MessengerAssistant
  # NOTE: this represents CareConnect facebook page
  # -----------------------------------------------
  class FacebookPage < ApplicationBase
    include FaradayConnection

    connection_to(GRAPH_FACEBOOK_URL)

    option :app_id, default: -> { ENV.fetch("MESSENGER_ASSISTANT_APP_ID") { Rails.application.credentials.messenger_assistant.app_id! } }
    option :app_secret, default: -> { ENV.fetch("MESSENGER_ASSISTANT_APP_SECRET") { Rails.application.credentials.messenger_assistant.app_secret! } }
    option :page_access_token, default: -> { ENV.fetch("MESSENGER_ASSISTANT_TOKEN") { Rails.application.credentials.messenger_assistant.token! } }
    option :page_id, default: -> { ENV.fetch("MESSENGER_ASSISTANT_PAGE_ID") { Rails.application.credentials.messenger_assistant.page_id! } }
    option :conversation, default: -> {}

    def setup_get_started
      post("/me/messenger_profile?access_token=#{page_access_token}") do |json|
        json.get_started do
          # NOTE: message meant for the AI Assistant
          json.payload "introduce yourself"
        end
      end
    end

    def get_sender_profile(sender_id)
      get("/#{sender_id}?access_token=#{page_access_token}") do |json|
        json.access_token page_access_token
        json.fields "first_name,last_name"
      end
    end

    def valid_hub_signature?(request)
      request_signature = request.headers.fetch("X-Hub-Signature-256").split("=").last

      OpenSSL::HMAC.hexdigest(
        OpenSSL::Digest.new("sha256"),
        app_secret,
        request.body.read.encode("utf-8")
      ) == request_signature
    end
  end
end
