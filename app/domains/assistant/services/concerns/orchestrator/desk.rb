# frozen_string_literal: true

module Assistant
  module Orchestrator::Desk # rubocop:disable Style/ClassAndModuleChildren
    extend ActiveSupport::Concern

    DESK_CATEGORIES = %i[meta lookup analytics].freeze

    def run_desk(message:, category:)
      preserve_awaiting = dispatch_awaiting? # read aside must not clobber a pending write
      desk              = resolve_desk_chat
      baseline          = desk.messages.maximum(:id).to_i
      response          = desk.ask(message).content
      attach_charts!(response, desk: desk, since_id: baseline)
      answer            = response.is_a?(Hash) ? response["message"] : nil
      followup          = answer.to_s.strip.end_with?("?") ||
        (response.is_a?(Hash) && response["status"] == "confirmation")

      unless preserve_awaiting
        followup ? set_awaiting!(category, "followup") : SessionStore.clear(chat)
      end

      if response["status"] == "unfulfilled"
        SessionStore.clear(chat)
        desk.status_closed!
      end

      chat.add_message(
        role: :assistant,
        content: response.to_json
      )
    rescue => e
      log_error("Desk failure", e)
      Sentry.capture_exception(e)
      chat.add_message(
        role: :assistant,
        content: {status: :done, message: DeskAgent::READ_FAILURE_REPLY}.to_json
      )
    end

    def resolve_desk_chat
      DeskAgent.resolve_for(chat)
    end

    # Build render-ready charts from the `analyze` tool calls that actually ran
    # this desk turn (not from a separate LLM directive, which the model often
    # omits). Shared with ReactAgent's ask_desk — see DeskAgent.attach_charts!.
    def attach_charts!(response, desk:, since_id:)
      DeskAgent.attach_charts!(response, desk: desk, since_id: since_id)
    end

    def desk_category?(category)
      DESK_CATEGORIES.include?(category)
    end
  end
end
