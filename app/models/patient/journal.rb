# frozen_string_literal: true

module Patient
  # tenant model
  # care provider get's a copy of the patients journal
  class Journal < ApplicationRecord
    include Hashid::Rails

    belongs_to :record
    enum :status, [
      :draft,
      :published
    ], prefix: true
  end
end
