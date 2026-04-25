# frozen_string_literal: true

module Assistant
  module ChatAI::TransientInstructions
    extend ActiveSupport::Concern

    COLLECTION_THRESHOLD_COUNT = 20

    class_methods do
      def find_or_create_by!(...)
        record = super
        ApplySystemPrompt.call(record).value_or(record)
      end
    end

    class ApplySystemPrompt < ApplicationBase

      option :available_providers_today, default: -> { Provider.available_today }
      option :customer_in_session_list, default: -> { Calendar.in_session_list }
      option :customer_waiting_list, default: -> { Calendar.waiting_list }

      option :query_booking_list_today, default: -> { Calendar::Event.list_today }

      def call(chat_ai)
        transient_system_messages = []

        if reasonable_collection_size?(available_providers_today)
          transient_system_messages << 'available_providers_today'
          TransientSystemMessage.available_providers_today ||= available_providers_today.map(&:to_string_hash_chat)
        end

        if reasonable_collection_size?(query_booking_list_today)
          transient_system_messages << 'customer_in_session_list'
          TransientSystemMessage.customer_in_session_list ||= customer_in_session_list.map(&:to_string_hash_chat)

          transient_system_messages << 'customer_waiting_list'
          TransientSystemMessage.customer_waiting_list ||= customer_waiting_list.map(&:to_string_hash_chat)
        end

        if transient_system_messages.present? && chat_ai.previously_new_record?
          chat_ai.with_instructions(
            { transient_system_messages: transient_system_messages }.to_json,
            append: true
          )
        end

        Success(chat_ai)
      end

      def reasonable_collection_size?(record)
        record.count <= COLLECTION_THRESHOLD_COUNT
      end
    end
  end
end
