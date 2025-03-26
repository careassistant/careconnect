# frozen_string_literal: true

module Customer
  CODE_CHARSET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'

  def self.table_name_prefix
    "customer_"
  end
end
