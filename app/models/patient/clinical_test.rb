# frozen_string_literal: true

module Patient
  class ClinicalTest < ApplicationRecord
    belongs_to :record
  end
end
