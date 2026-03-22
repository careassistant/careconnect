# frozen_string_literal: true

module ApplicationCable
  class Connection < ActionCable::Connection::Base
    identified_by :current_account
    identified_by :current_tenant

    def connect
      self.current_account = find_verified_account
      self.current_tenant = current_account.current_tenant
      switch_tenant!
    end

    protected

    def switch_tenant!
      current_tenant.switch!
    end

    private

    def find_verified_account
      account = env["warden"]&.user(:account)
      reject_unauthorized_connection unless account
      account
    end
  end
end
