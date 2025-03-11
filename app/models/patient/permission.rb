# frozen_string_literal: true

module Patient
  # public model
  class Permission < ApplicationRecord
    include Hashid::Rails

    belongs_to :account
    belongs_to :record, type: :uuid
    belongs_to :provider, class_name: 'Practitioner::Organization'

    enum :status [
      :authored,
      :pending,
      :granted,
      :revoked
    ], prefix: :status
  end
end
