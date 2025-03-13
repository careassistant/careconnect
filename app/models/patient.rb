# frozen_string_literal: true

module Patient
  CODE_CHARSET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'

  def self.table_name_prefix
    "patient_"
  end
end
