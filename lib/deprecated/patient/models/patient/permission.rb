# frozen_string_literal: true

module Patient
  # public model
  class Permission < ApplicationRecord
    include Hashid::Rails

    enum :status, {authored: 0, pending: 1, granted: 2, revoked: 3}, prefix: :status

    belongs_to :account
    # belongs_to :record, type: :uuid
    belongs_to :provider, class_name: "Practitioner::Organization"
  end
end
