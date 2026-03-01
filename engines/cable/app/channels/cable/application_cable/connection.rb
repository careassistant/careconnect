# frozen_string_literal: true

module Cable
  module ApplicationCable
    class Connection < ActionCable::Connection::Base
      identified_by :current_account

      def connect
        self.current_account = find_verified_account
      end

      private

      def find_verified_account
        account = env["warden"]&.user(:account)
        reject_unauthorized_connection unless account
        account
      end
    end
  end
end
