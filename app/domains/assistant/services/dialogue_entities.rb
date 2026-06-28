# frozen_string_literal: true

module Assistant
  # Derives a lightweight pronoun → entity map for the current conversation so a
  # reply like "queue her for Alice" can be resolved ("her" → "Maria") before
  # ResponseGate ranks it against the prior task. Built from the most recent
  # customer/provider name surfaced by the dispatch tool calls
  # (Chat#all_tool_calls + each tool call's result).
  #
  # Heuristic and best-effort: personal pronouns map to the last customer (the
  # usual action subject), falling back to the last provider. Returns {} when
  # nothing is resolvable, in which case ResponseGate simply skips pronoun
  # substitution. Ambiguous/implicit references ("the usual") are out of scope.
  module DialogueEntities
    module_function

    PRONOUNS = %w[her him them].freeze

    def for(chat)
      customer, provider = recent_customer_and_provider(chat)
      person             = customer.presence || provider.presence
      return {} if person.blank?

      PRONOUNS.index_with { person }
    end

    # Walk tool calls newest-first, returning the first customer name and first
    # provider name found in their results.
    def recent_customer_and_provider(chat)
      customer = nil
      provider = nil
      chat.all_tool_calls.to_a.reverse_each do |tool_call|
        result = parse_result(tool_call)
        next if result.blank?

        customer ||= customer_name(tool_call.name, result)
        provider ||= provider_name(tool_call.name, result)
        break if customer && provider
      end
      [customer, provider]
    end

    def customer_name(tool, result)
      case tool
      when "find_customer" then result.dig("matches", 0, "full_name")
      when "transfer_customer" then result["customer_name"]
      else resolve_customer(result["customer_code"])
      end
    end

    def provider_name(tool, result)
      case tool
      when "find_provider" then result.dig("matches", 0, "full_name")
      when "find_active_session" then result["provider_name"]
      else resolve_provider(result["provider_code"])
      end
    end

    def resolve_customer(code)
      return nil if code.blank?

      Customer::Record.find_by_hashid(code)&.full_name
    end

    def resolve_provider(code)
      return nil if code.blank?

      Provider::Profile.find_by(code: code)&.full_name
    end

    def parse_result(tool_call)
      content = tool_call.result&.content
      return nil if content.blank?

      content.is_a?(Hash) ? content : JSON.parse(content)
    rescue JSON::ParserError
      nil
    end

    private_class_method(
      :recent_customer_and_provider,
      :customer_name,
      :provider_name,
      :resolve_customer,
      :resolve_provider,
      :parse_result
    )
  end
end
