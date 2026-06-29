# frozen_string_literal: true

module Assistant
  module Orchestrator::FastPath # rubocop:disable Style/ClassAndModuleChildren
    extend ActiveSupport::Concern

    # Raised when a tool in a fast-path chain returns an {error:} result. Carries
    # the already-humanized message so the rescue can surface it to the user and
    # the surrounding transaction rolls back.
    FastCommandError = Class.new(StandardError)

    GENERIC_FAILURE_REPLY = "I couldn't complete that — could you try again?"

    # User-facing copy for the error keys the session-op tools return.
    ERROR_MESSAGES = {
      no_cashier: "Please check in as a cashier first to manage sessions.",
      "not_found" => "I couldn't find that record — it may have already changed.",
      "not_in_session" => "That session isn't in progress right now.",
      "provider_not_found" => "I couldn't find that provider.",
      "provider_unavailable" => "That provider isn't available today.",
      "provider_busy" => "That provider is already in a session.",
      "already_queued" => "That customer is already in the queue.",
      "duplicate" => "A customer with that phone number already exists.",
      "invalid" => "I couldn't save that — please check the details."
    }.freeze

    # Try to handle the message as a deterministic structured command. Returns
    # true when handled (the caller must stop), false to fall through to the LLM
    # pipeline. Skipped while a confirmation/answer is pending so a mid-flow
    # command doesn't bypass the existing topic-shift handling.
    def attempt_fast_path(message)
      return false if awaiting?

      match = CommandParser.match(message)
      return false unless match

      run_fast_command(match)
      true
    end

    private

    def run_fast_command(match)
      transaction do
        results = run_chain(match)
        chat.add_message(
          role: :assistant,
          content: {status: :done, message: compose_summary(results)}.to_json
        )
      end
      Broadcaster.push
    rescue FastCommandError => e
      chat.add_message(role: :assistant, content: {status: :failure, message: e.message}.to_json)
    rescue => e
      log_error("Fast-path failure", e)
      chat.add_message(
        role: :assistant,
        content: {status: :failure, message: "General failure encountered #{chat.id}", error: e.message}.to_json
      )
      Sentry.capture_exception(e)
    end

    # Builds and runs the tool chain for the matched intent, threading results
    # where a later tool needs an earlier one's output. Raises FastCommandError
    # on the first tool that returns an {error:} so the transaction rolls back.
    def run_chain(match)
      case match.intent
      when :finish
        [run_tool(Tools::FinishSession, match.slots)]
      when :start
        [run_tool(Tools::StartQueuedSession, match.slots)]
      when :queue_new, :queue_new_bare
        created    = run_tool(Tools::CreateCustomer, full_name: match.slots[:full_name])
        queue_args = {customer_code: created[:code], provider_code: match.slots[:provider_code]}.compact
        [created, run_tool(Tools::QueueCustomer, queue_args)]
      end
    end

    def run_tool(klass, args)
      result = klass.new.call(args)
      raise FastCommandError, humanize_error(result) if result.is_a?(Hash) && result[:error]

      result
    end

    def compose_summary(results)
      results.filter_map { |r| r[:summary] }.join(" ").presence || GENERIC_FAILURE_REPLY
    end

    def humanize_error(result)
      error = result[:error]
      return service_unavailable_message(result) if error == "service_unavailable"
      return not_queued_message(result) if error == "not_queued"

      ERROR_MESSAGES[error] || result[:summary] || result[:message] || GENERIC_FAILURE_REPLY
    end

    def service_unavailable_message(result)
      "I couldn't find the service(s): #{Array(result[:codes]).join(", ")}."
    end

    def not_queued_message(result)
      "That session isn't in the queue anymore (it's #{result[:current_status]})."
    end
  end
end
