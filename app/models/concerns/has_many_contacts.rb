# frozen_string_literal: true

module HasManyContacts
  extend ActiveSupport::Concern

  included do
    # contacts can be, email, phonenumber, address, messenger, instagram
    has_many :contacts, class_name: "Contact::Record", as: :owner, dependent: :destroy do
      def address
        addresses.primary.first
      end

      def address!(...)
        address || addresses.primary.build(...)
      end

      def number
        numbers.primary.first
      end

      def number!(...)
        number || numbers.primary.build(...)
      end

      def email
        emails.primary.first
      end

      def email!(...)
        email || emails.primary.build(...)
      end

      def messenger
        messengers.primary.first
      end
    end
  end
end
