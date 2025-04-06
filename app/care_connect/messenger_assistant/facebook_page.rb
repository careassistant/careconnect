# frozen_string_literal: true

# NOTE: this is the CareConnect facebook page representation
module MessengerAssistant
  class FacebookPage < ApplicationBase
    option :app_id, default: -> { ENV.fetch("MESSENGER_ASSISTANT_APP_ID") }
    option :app_secret, default: -> { ENV.fetch("MESSENGER_ASSISTANT_APP_SECRET") }
    option :page_token, default: -> { ENV.fetch("MESSENGER_ASSISTANT_TOKEN") }
    option :page_id, default: -> { ENV.fetch("MESSENGER_ASSISTANT_PAGE_ID") }

    def id
      app_id
    end

    def setup_get_started
      # curl -X POST -H "Content-Type: application/json" -d '{
      #   "get_started": {"payload": "<postback_payload>"}
      # }' "https://graph.facebook.com/v2.6/me/messenger_profile?access_token=<PAGE_ACCESS_TOKEN>"
      Faraday.post(
        "#{GRAPH_FACEBOOK_URL}/#{sender_id}",
        params: {
          get_start: "hello"
        }
      )
    end

    class << self
      def conn
        @conn = Faraday.new(GRAPH_FACEBOOK_URL)
      end
    end
  end
end
