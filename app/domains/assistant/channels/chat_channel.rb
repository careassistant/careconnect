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

      BroadcastOnSubscribeJob.perform_later
    end

    def unsubscribed
      stop_all_streams
    end

    def ask(data)
      broadcast_to(current_account, {thinking: true})
      # ChatAskJob.perform_later(current_account.id, data)
      # ReactChatJob.perform_later(current_account.id, data)
      ReActAssistantChatJob.perform_later(current_account.id, data)
    end

    def checkin(data)
      cashier         = Commerce::CashierCheckin.call(
        account: current_account,
        opening_cash_cents: data["opening_cash_cents"]
      )
      Current.cashier = cashier
      broadcast_to(current_account, {cashier: cashier.to_string_hash_chat})
    rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique => e
      broadcast_to(current_account, {cashier_error: e.message})
    end

    def checkout(data)
      cashier = Commerce::Cashier.current_for(current_account)
      return broadcast_to(current_account, {cashier: nil}) if cashier.nil?

      Commerce::CashierCheckout.call(
        cashier: cashier,
        closing_cash_cents: data["closing_cash_cents"]
      )
      Current.cashier = nil
      broadcast_to(current_account, {cashier: nil})
    end
  end
end
