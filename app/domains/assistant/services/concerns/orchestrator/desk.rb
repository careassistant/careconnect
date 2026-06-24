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
      id = chat.children.status_open.where(agent: DeskAgent.name).ids.first
      agent = id.present? ? DeskAgent.find(id) : DeskAgent.create_agent!(parent: chat)
      if agent.idle_chat?(since: 1.hour.ago)
        agent.status_closed!
        agent = DeskAgent.create_agent!(parent: chat)
      end
      agent
    end

    # Build render-ready charts from the `analyze` tool calls that actually ran
    # this desk turn (not from a separate LLM directive, which the model often
    # omits). ChartDeriver turns the structured tool-call arguments into chart
    # specs; ChartBuilder recomputes faithful numbers via the canonical analytics
    # path. A chart failure must never break the text reply, so on any error the
    # charts are simply dropped.
    def attach_charts!(response, desk:, since_id:)
      return unless response.is_a?(Hash)

      hint       = response.delete("chart_hint") # internal-only: refines type, not shown
      directives = ChartDeriver.call(tool_calls: recent_analyze_calls(desk, since_id), hint: hint)
      charts     = ChartBuilder.call(charts: directives)
      if charts.present?
        response["charts"] = charts
      else
        response.delete("charts")
      end
    rescue => e
      log_error("Chart build failure", e)
      response.delete("charts") if response.is_a?(Hash)
    end

    # The analyze tool calls recorded on the desk chat after `since_id` — i.e.
    # those produced by the just-completed `desk.ask`.
    def recent_analyze_calls(desk, since_id)
      message_ids = desk.messages.where("#{Message.table_name}.id > ?", since_id).ids
      return [] if message_ids.empty?

      ToolCall.where(assistant_message_id: message_ids, name: ChartDeriver::ANALYZE_TOOL_NAME).order(:id)
    end

    def desk_category?(category)
      DESK_CATEGORIES.include?(category)
    end
  end
end
