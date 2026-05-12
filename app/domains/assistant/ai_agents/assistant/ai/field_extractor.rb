# frozen_string_literal: true

module Assistant
  module AI
    module FieldExtractor
      class SessionSchema < RubyLLM::Schema
        string :customer_name,
          description: "Full name of the customer who will receive the service. Examples: 'Juan Dela Cruz', 'Maria'.",
          required: false
        string :customer_code,
          description: "Customer code if explicitly mentioned in the message (e.g. C-ABC, CXYZ).",
          required: false
        array :service_names,
          description: "List of services or treatments mentioned in the message. Examples: 'haircut', 'massage', 'manicure', 'hair color', 'pedicure'. Always extract these even if only one is mentioned.",
          required: false do
          string :service
        end
        string :provider_name,
          description: "Full or partial name of the staff member, barber, masseuse, or provider who will perform the service. Examples: 'John', 'John Santos'.",
          required: false
      end

      class CustomerCreateSchema < RubyLLM::Schema
        string :full_name,
          description: "Full name of the customer to create. Example: 'Juan Dela Cruz'.",
          required: false
        string :contact_number,
          description: "Customer phone number if explicitly provided (digits, may include +country code and dashes).",
          required: false
        string :email,
          description: "Customer email address if explicitly provided.",
          required: false
      end

      class CustomerQuerySchema < RubyLLM::Schema
        string :customer_code,
          description: "Customer code (e.g. C-ABC, CXYZ) if mentioned in the message.",
          required: false
        string :customer_name,
          description: "Customer name or partial name to search by.",
          required: false
        string :contact_number,
          description: "Phone number or partial number to search by.",
          required: false
      end

      class CustomerUpdateSchema < RubyLLM::Schema
        string :customer_code,
          description: "Customer code (e.g. C-ABC) of the customer being updated, if mentioned.",
          required: false
        string :customer_name,
          description: "Name of the customer being updated, if the code is not given.",
          required: false
        string :attribute,
          description: "Which attribute to change. One of: name, email, contact_number.",
          required: false
        string :value,
          description: "The new value for the attribute.",
          required: false
      end

      class RemoveOrderSchema < RubyLLM::Schema
        string :order_id,
          description: "Order ID if mentioned.",
          required: false
        string :customer_code,
          description: "Customer code if mentioned.",
          required: false
        string :customer_name,
          description: "Customer name if code not given.",
          required: false
        string :item_name,
          description: "Name of the item to remove from the order.",
          required: false
      end

      class IssueInvoiceSchema < RubyLLM::Schema
        string :order_id,
          description: "Order ID if mentioned.",
          required: false
        string :customer_code,
          description: "Customer code if mentioned.",
          required: false
        string :customer_name,
          description: "Customer name if the code is not given.",
          required: false
      end

      class QueueCustomerSchema < RubyLLM::Schema
        string :customer_code,
          description: "Customer code (e.g. C-ABC) if mentioned.",
          required: false
        string :customer_name,
          description: "Customer name if the code is not given.",
          required: false
        string :provider_name,
          description: "Provider/staff name the customer should be queued to.",
          required: false
      end

      class FinishSessionSchema < RubyLLM::Schema
        string :session_code,
          description: "Event/session code (queue_id) if explicitly mentioned.",
          required: false
        string :customer_code,
          description: "Customer code (e.g. C-ABC) if mentioned.",
          required: false
        string :customer_name,
          description: "Customer name if neither session nor customer code is given.",
          required: false
      end

      class AddOrderSchema < RubyLLM::Schema
        string :order_id,
          description: "Order ID if explicitly mentioned (e.g. order #1042).",
          required: false
        string :customer_code,
          description: "Customer code if mentioned (e.g. C-ABC).",
          required: false
        string :customer_name,
          description: "Customer name if the code is not given.",
          required: false
        string :item_kind,
          description: "Either 'service' or 'product'. Default to service if not specified.",
          required: false
        string :item_name,
          description: "The service or product name to add (e.g. 'haircut', 'shampoo').",
          required: false
        string :quantity,
          description: "How many to add. Default 1 if not mentioned.",
          required: false
      end

      SYSTEM_PROMPT = <<~PROMPT
        You extract structured fields from a service-industry booking request
        (salon, barbershop, spa). The user message is a free-text command from
        staff to book a session for a customer.

        Identify and extract:
          - customer_name: who is being served
          - service_names: ALL services or treatments mentioned (haircut, massage,
            manicure, hair color, etc.). Even one service must be returned as an
            array element.
          - provider_name: the staff member who will perform the service
          - customer_code: a code like C-ABC if explicitly written in the message

        Only include fields that are present in the message. Do not invent data.
      PROMPT

      def self.extract_session_fields(user_message)
        chat = RubyLLM.chat(
          model: "mistral-small-latest",
          provider: :mistral,
          assume_model_exists: true
        )
        chat.add_message(role: :system, content: SYSTEM_PROMPT)
        raw  = chat.with_schema(SessionSchema).ask(user_message).content

        data = raw.is_a?(String) ? JSON.parse(raw) : raw
        data = data.transform_keys(&:to_sym)

        # Flatten service_names: schema returns array of objects [{service: "haircut"}]
        if data[:service_names].is_a?(Array)
          data[:service_names] = data[:service_names].filter_map do |item|
            item.is_a?(Hash) ? (item["service"] || item[:service]) : item
          end
        end

        data
      rescue JSON::ParserError
        {}
      end

      def self.extract_customer_query(user_message)
        chat = RubyLLM.chat(
          model: "mistral-small-latest",
          provider: :mistral,
          assume_model_exists: true
        )
        chat.add_message(role: :system, content: <<~PROMPT)
          You extract search criteria from a request to look up a customer at a
          salon/barbershop/spa. The user message asks to find a customer by
          code, name, or phone number.

          Extract whichever of these is mentioned:
            - customer_code: a code like C-ABC if explicitly written
            - customer_name: a name or partial name
            - contact_number: a phone number or partial number

          Only include fields explicitly present.
        PROMPT
        raw  = chat.with_schema(CustomerQuerySchema).ask(user_message).content
        data = raw.is_a?(String) ? JSON.parse(raw) : raw
        data.transform_keys(&:to_sym)
      rescue JSON::ParserError
        {}
      end

      def self.extract_customer_update_fields(user_message)
        chat = RubyLLM.chat(
          model: "mistral-small-latest",
          provider: :mistral,
          assume_model_exists: true
        )
        chat.add_message(role: :system, content: <<~PROMPT)
          You extract fields from a request to update an existing customer
          record at a salon/barbershop/spa.

          Extract:
            - customer_code OR customer_name: who is being updated
            - attribute: one of name, email, contact_number
            - value: the new value
        PROMPT
        raw  = chat.with_schema(CustomerUpdateSchema).ask(user_message).content
        data = raw.is_a?(String) ? JSON.parse(raw) : raw
        data.transform_keys(&:to_sym)
      rescue JSON::ParserError
        {}
      end

      def self.extract_add_order_fields(user_message)
        chat = RubyLLM.chat(
          model: "mistral-small-latest",
          provider: :mistral,
          assume_model_exists: true
        )
        chat.add_message(role: :system, content: <<~PROMPT)
          You extract fields from a request to add a line item to an existing
          order at a salon/barbershop/spa.

          Extract:
            - order_id OR customer_code OR customer_name (one is required)
            - item_kind: 'service' or 'product' (defaults to 'service')
            - item_name: the catalog item name to add
            - quantity: defaults to 1
        PROMPT
        raw  = chat.with_schema(AddOrderSchema).ask(user_message).content
        data = raw.is_a?(String) ? JSON.parse(raw) : raw
        data.transform_keys(&:to_sym)
      rescue JSON::ParserError
        {}
      end

      def self.extract_remove_order_fields(user_message)
        chat = RubyLLM.chat(
          model: "mistral-small-latest",
          provider: :mistral,
          assume_model_exists: true
        )
        chat.add_message(role: :system, content: <<~PROMPT)
          You extract fields from a request to remove a line item from an
          existing order at a salon/barbershop/spa.

          Extract:
            - order_id OR customer_code OR customer_name
            - item_name: the line item to remove
        PROMPT
        raw  = chat.with_schema(RemoveOrderSchema).ask(user_message).content
        data = raw.is_a?(String) ? JSON.parse(raw) : raw
        data.transform_keys(&:to_sym)
      rescue JSON::ParserError
        {}
      end

      def self.extract_invoice_fields(user_message)
        chat = RubyLLM.chat(
          model: "mistral-small-latest",
          provider: :mistral,
          assume_model_exists: true
        )
        chat.add_message(role: :system, content: <<~PROMPT)
          You extract fields from a request to issue an invoice / finalize an
          order at a salon/barbershop/spa.

          Extract:
            - order_id OR customer_code OR customer_name (one is required)
        PROMPT
        raw  = chat.with_schema(IssueInvoiceSchema).ask(user_message).content
        data = raw.is_a?(String) ? JSON.parse(raw) : raw
        data.transform_keys(&:to_sym)
      rescue JSON::ParserError
        {}
      end

      def self.extract_queue_fields(user_message)
        chat = RubyLLM.chat(
          model: "mistral-small-latest",
          provider: :mistral,
          assume_model_exists: true
        )
        chat.add_message(role: :system, content: <<~PROMPT)
          You extract fields from a request to queue a customer at a
          salon/barbershop/spa — adding them to the waiting list to be served
          by a provider later. This is NOT starting a session immediately
          (that's walk_in_session) — only queuing.

          Extract:
            - customer_code OR customer_name (one is required)
            - provider_name: the staff member to queue them with (if mentioned)
        PROMPT
        raw  = chat.with_schema(QueueCustomerSchema).ask(user_message).content
        data = raw.is_a?(String) ? JSON.parse(raw) : raw
        data.transform_keys(&:to_sym)
      rescue JSON::ParserError
        {}
      end

      def self.extract_finish_fields(user_message)
        chat = RubyLLM.chat(
          model: "mistral-small-latest",
          provider: :mistral,
          assume_model_exists: true
        )
        chat.add_message(role: :system, content: <<~PROMPT)
          You extract fields from a request to FINISH an in-progress session
          at a salon/barbershop/spa. The user wants to end the current session
          for a customer.

          Extract:
            - session_code OR customer_code OR customer_name (one is required)
        PROMPT
        raw  = chat.with_schema(FinishSessionSchema).ask(user_message).content
        data = raw.is_a?(String) ? JSON.parse(raw) : raw
        data.transform_keys(&:to_sym)
      rescue JSON::ParserError
        {}
      end

      def self.extract_customer_fields(user_message)
        chat = RubyLLM.chat(
          model: "mistral-small-latest",
          provider: :mistral,
          assume_model_exists: true
        )
        chat.add_message(role: :system, content: <<~PROMPT)
          You extract fields from a request to create a new customer record at a
          salon/barbershop/spa. The user message is from staff describing the
          customer's name and optionally contact details.

          Extract:
            - full_name: the customer's name
            - contact_number: phone if mentioned (any format)
            - email: email if mentioned

          Only include fields explicitly present in the message.
        PROMPT
        raw  = chat.with_schema(CustomerCreateSchema).ask(user_message).content
        data = raw.is_a?(String) ? JSON.parse(raw) : raw
        data.transform_keys(&:to_sym)
      rescue JSON::ParserError
        {}
      end
    end
  end
end
