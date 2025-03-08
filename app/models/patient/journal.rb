# frozen_string_literal: true

module Patient
  class Journal < ApplicationRecord
    belongs_to :record
  end
end
