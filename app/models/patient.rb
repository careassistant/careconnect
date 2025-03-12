# frozen_string_literal: true

module Patient
  CODE_CHARSET = 'BCDFGHKLMNPRST987654321'

  def self.table_name_prefix
    "patient_"
  end
end
