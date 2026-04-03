# frozen_string_literal: true

module ApplicationCable
  class Channel < ActionCable::Channel::Base
    def perform_action(data)
      switch_tenant!
      Current.account      = current_account
      Current.organization = current_tenant
      super
    end
  end
end
