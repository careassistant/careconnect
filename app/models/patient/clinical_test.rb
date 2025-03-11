# frozen_string_literal: true

module Patient
  class ClinicalTest < ApplicationRecord
    include Hashid::Rails

    belongs_to :record
  end
end
