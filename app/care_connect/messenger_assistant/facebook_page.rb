# frozen_string_literal: true

# NOTE: this is the CareConnect facebook page representationt
module MessengerAssistant
  class FacebookPage < ApplicationBase
    option :app_id, default: -> { ENV.fetch("MESSENGER_ASSISTANT_APP_ID") }
    option :app_secret, default: -> { ENV.fetch("MESSENGER_ASSISTANT_APP_SECRET") }
    option :page_token, default: -> { ENV.fetch("MESSENGER_ASSISTANT_TOKEN") }
    option :page_id, default: -> { ENV.fetch("MESSENGER_ASSISTANT_PAGE_ID") }

    def id
      app_id
    end
  end
end
