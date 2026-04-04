# frozen_string_literal: true

module ApplicationCable
  class Channel < ActionCable::Channel::Base
    def perform_action(data)
      current_tenant.switch!
      Current.account      = current_account
      Current.organization = current_tenant
      super
    end

    def audited_current_account(&)
      Audited.audit_class.as_user(Current.account, &)
    end
  end
end
