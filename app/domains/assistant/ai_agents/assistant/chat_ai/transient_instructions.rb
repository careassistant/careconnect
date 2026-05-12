# frozen_string_literal: true

module Assistant
  module ChatAI::TransientInstructions
    extend ActiveSupport::Concern

    COLLECTION_THRESHOLD_COUNT = 20

    class_methods do
      def find_or_create_by!(...)
        record = super
        @transient_messages ||= %i[available_providers_today customer_in_session_list customer_waiting_list]
        ApplySystemPrompt.new(transient_messages: @transient_messages).call(record).value_or(record)
      end

      def apply_transient_messages(*only)
        @transient_messages = only
      end
    end

    class ApplySystemPrompt < ApplicationBase

      option :transient_messages
      option :available_providers_today, default: -> { Provider.available_today }
      option :customer_in_session_list, default: -> { Calendar.in_session_list }
      option :customer_waiting_list, default: -> { Calendar.waiting_list }

      option :query_booking_list_today, default: -> { Calendar::Event.list_today }

      def call(chat_ai)
        transient_system_messages = []

        if apply?(:available_providers_today) \
            && reasonable_collection_size?(available_providers_today)
          transient_system_messages << 'available_providers_today'
          TransientSystemMessage.available_providers_today ||= available_providers_today.map(&:to_string_hash_chat)
        end

        if (apply?(:customer_in_session_list) || apply?(:customer_waiting_list)) \
            && reasonable_collection_size?(query_booking_list_today)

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

      def apply?(message)
        transient_messages.include?(message)
      end

      def reasonable_collection_size?(record)
        record.count <= COLLECTION_THRESHOLD_COUNT
      end
    end
  end
end
