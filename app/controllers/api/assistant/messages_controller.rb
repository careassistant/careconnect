# frozen_string_literal: true

module API
  module Assistant
    class MessagesController < API::BaseController
      def index
        chat = current_account.chats.parent.recent.first
        return render json: [] unless chat

        render json: account_messages
      end

      private

      def account_messages
        query_account_messages
          .filter_map do |message|
            message.message_record["reply"] if message.text_present?
          end
      end

      def query_account_messages
        current_account
          .messages
          .parent_chat
          .assistant_user_conversations
          .without_tool_calls
          .exclude_statuses(%w[ephemeral failure])
          .created(created_at)
          .limit(page_size)
          .chronological
      end

      def created_at
        if earlier_time > 0
          ..Time.zone.at(earlier_time)
        else
          Time.current.beginning_of_day..
        end
      end

      def earlier_time
        params.fetch("earlier_time", 0).to_i
      end

      def page_size
        return nil if earlier_time == 0

        [(params[:limit] || 20).to_i, 100].min
      end
    end
  end
end
