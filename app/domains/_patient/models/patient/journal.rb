# frozen_string_literal: true

module Patient
  # tenant model
  # care provider get's a copy of the patients journal
  class Journal < ApplicationRecord
    include Hashid::Rails

    enum :status, {draft: 0, published: 1}, prefix: true

    belongs_to :record
  end
end
