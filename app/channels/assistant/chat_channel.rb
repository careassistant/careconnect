# frozen_string_literal: true

module Assistant
  class ChatChannel < ApplicationCable::Channel
    delegate :broadcast_to, to: :class

    def subscribed
      # @chat = ChatAgent.find_or_create_by(account: current_account) # supervisor agent
      # @chat = Customer::ChatAgent.find_or_create_by(account: current_account)
      # stream_from "cable:chat:#{params[:conversation_id]}"
      Rails.logger.info("chat_channel subscribed #{current_account.id}")
      stream_for current_account
      stream_for current_tenant
      SendAvailableServicesJob.perform_later
      SendAvailableProvidersJob.perform_later
      SendCustomersTodayJob.perform_later
      # SendBookingsTodayJob.perform_later(current_account.id)
    end

    def unsubscribed
      stop_all_streams
    end

    def ask(data)
      broadcast_to(current_account, { thinking: true })
      ChatAskJob.perform_later(current_account.id, data)
    end
  end
end
