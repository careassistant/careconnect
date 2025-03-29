# frozen_string_literal: true

module Customer
  CODE_CHARSET                 = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
  RESULT_LIMIT                 = 20
  NEIGHBOR_DISTANCE_TOLERENACE = 0.20

  module_function

  extend ActiveModel::Translation

  def table_name_prefix
    "customer_"
  end

  def t(...)
    Record.human_attribute_name(...)
  end

  def l(...)
    I18n.l(...)
  end
end
