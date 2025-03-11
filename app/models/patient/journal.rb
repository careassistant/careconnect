# frozen_string_literal: true

module Patient
  class Journal < ApplicationRecord
    include Hashid::Rails

    belongs_to :record
    enum :status, [
      :draft,
      :published
    ], prefix: true
  end
end
