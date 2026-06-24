# frozen_string_literal: true

module Assistant
  module Orchestrator::Actor # rubocop:disable Style/ClassAndModuleChildren
    extend ActiveSupport::Concern

    def run_actor(category:, gate:, prior_status:, parsed:, chat_dispatch:)
      transaction do
        allowed    = compute_allowed_writes(
          named: parsed.tool_names,
          category: category,
          gate: gate,
          prior_status: prior_status
        )
        actor_chat = ActorAgent.create_agent!(
          parent: chat,
          category: category,
          tool_whitelist: allowed
        )
        actor_chat.status_closed!
        chat_dispatch.status_closed!
        SessionStore.clear(chat)
        actor_resp = actor_chat.ask(parsed.prompt)

        raise_abort! if force_abort?

        chat.add_message(
          role: :assistant,
          content: {
            status: :done,
            message: actor_resp.content
          }.to_json
        )
      end
      Broadcaster.push
    rescue => e
      log_error("Actor failure", e)
      chat.add_message(
        role: :assistant,
        content: {
          status: :failure,
          message: "General failure encountered #{chat.id}",
          error: e.message,
          parsed: parsed
        }.to_json
      )
      Sentry.capture_exception(e)
    rescue AbortError
      chat_dispatch.status_closed!
      SessionStore.clear(chat)
    end
  end
end
