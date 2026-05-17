# frozen_string_literal: true

module Assistant
  module AI
    # LLM service: break a multi-intent message into an ordered task list
    # with pre-extracted params per task. The Planner consumes the output
    # and runs each task via the agent's advance_with_params entry point.
    class PlannerDecomposer
      KNOWN_PARAM_KEYS = %i[
        customer_name customer_code full_name contact_number email
        provider_name service_names
        attribute value
        item_name item_kind quantity order_id
        session_code
      ].freeze

      class TaskItemSchema < RubyLLM::Schema
        string :agent,
          description: "Intent name. Must be one of the supported v2 intents.",
          required: true
        string :customer_name,  required: false
        string :customer_code,  required: false
        string :full_name,      required: false
        string :contact_number, required: false
        string :email,          required: false
        array  :service_names,  required: false do
          string :service
        end
        string :provider_name,  required: false
        string :attribute,      required: false
        string :value,          required: false
        string :item_name,      required: false
        string :item_kind,      required: false
        string :quantity,       required: false
        string :order_id,       required: false
        string :session_code,   required: false
      end

      class PlanSchema < RubyLLM::Schema
        array :tasks,
          description: "Ordered list of tasks to perform.",
          required: true,
          of: TaskItemSchema
      end

      def self.decompose(user_message, intents)
        chat = RubyLLM.chat(
          # model: "mistral-small-latest",
          # provider: :mistral,
          assume_model_exists: true
        )
        chat.add_message(role: :system, content: system_prompt(intents))
        raw   = chat.with_schema(PlanSchema).ask(user_message).content
        data  = raw.is_a?(String) ? JSON.parse(raw) : raw
        tasks = Array(data["tasks"] || data[:tasks])

        tasks.filter_map { |t| normalize_task(t) }
      rescue JSON::ParserError
        []
      end

      def self.system_prompt(intents)
        <<~PROMPT
          You break a multi-intent staff message at a salon/barbershop/spa
          into an ordered list of discrete tasks. Each task names one of the
          known intents and includes whatever fields are mentioned in the
          message.

          Known intents (use ONLY these — drop anything else):
          #{intents.join(", ")}

          For each task, return a flat object with:
            - agent: the intent name (string, from the list above)
            - customer_name: customer's name for that task (if mentioned)
            - full_name: customer full name for create_customer tasks (if mentioned)
            - provider_name: staff member name (if mentioned)
            - service_names: array of services for walk_in_session (if mentioned)
            - customer_code: code like C-ABC (if mentioned)
            - item_name: product/service name for add_order/remove_order
            - item_kind: "service" or "product" for add_order
            - quantity: how many for add_order (default 1)
            - attribute: which field to change for update_customer
            - value: new field value for update_customer
            - session_code: session/queue code for finish_session

          Only include fields that are explicitly mentioned for that task.
          Return tasks in execution order — earlier tasks first.
          Output raw JSON only. Do NOT wrap in markdown code fences.
        PROMPT
      end

      def self.normalize_task(raw_task)
        raw_task = raw_task.deep_symbolize_keys if raw_task.respond_to?(:deep_symbolize_keys)
        return nil unless raw_task[:agent]

        agent = raw_task[:agent].to_sym
        return nil unless Router::TASK_MAP.key?(agent)

        params = raw_task.slice(*KNOWN_PARAM_KEYS).reject { |_, v| v.nil? || v == "" }

        { agent: agent, params: params }
      end
    end
  end
end
