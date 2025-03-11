# frozen_string_literal: true

module Patient
  # tenant model
  # care provider get's a copy of the patients journal
  class ClinicalTest < ApplicationRecord
    belongs_to :record
  end
end
