# frozen_string_literal: true

module MessengerAssistant
  # NOTE: this represents CareConnect facebook page
  # -----------------------------------------------
  class FacebookPage < ApplicationBase
    include FaradayConnection

    connection_to(GRAPH_FACEBOOK_URL)

    option :app_id, default: -> { ENV.fetch("MESSENGER_ASSISTANT_APP_ID") }
    option :app_secret, default: -> { ENV.fetch("MESSENGER_ASSISTANT_APP_SECRET") }
    option :page_access_token, default: -> { ENV.fetch("MESSENGER_ASSISTANT_TOKEN") }
    option :page_id, default: -> { ENV.fetch("MESSENGER_ASSISTANT_PAGE_ID") }

    def setup_get_started
      post("/me/messenger_profile?access_token=#{page_access_token}") do |json|
        json.get_started do
          json.payload "welcome"
        end
      end
    end

    def get_sender_profile(sender_id)
      get("/#{sender_id}") do |json|
        json.access_token page_access_token
        json.fields "first_name,last_name"
      end
    end
  end
end
