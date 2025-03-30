# frozen_string_literal: true

module Practitioner
  class Account < ApplicationRecord
    include ToStringAttributes
    include UserLogin
    include PersonalDetails
    include Hashid::Rails

    has_many :records, dependent: :destroy

    has_many :conversations, class_name: "Conversation::Record", as: :owner, dependent: :destroy do
      def latest
      end
    end
  end
end
