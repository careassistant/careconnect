# frozen_string_literal: true

module Assistant
  class ChatChannel < ApplicationCable::Channel
    delegate :broadcast_to, to: :class

    def subscribed
      Rails.logger.info("chat_channel subscribed #{current_account.id}")

      stream_for current_account
      stream_for current_tenant

      Current.account      = current_account
      Current.organization = current_tenant

      # SendAvailableProductsServicesJob.perform_later
      # SendAvailableProvidersJob.perform_later
      # SendCustomersTodayJob.perform_later
      # SendOrdersTodayJob.perform_later
      BroadcastOnSubscribeJob.perform_later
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
