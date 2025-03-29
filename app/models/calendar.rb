# frozen_string_literal: true

module Calendar
  CODE_CHARSET = 'ABCDEFGHiJKLMNPoQRSTUVWXYZ1234567890'

  WDAY = {
    :sun => 0,
    :mon => 1,
    :tue => 2,
    :wed => 3,
    :thu => 4,
    :fri => 5,
    :sat => 6,
  }

  module_function

  extend ActiveModel::Translation

  def table_name_prefix
    "calendar_"
  end

  def t(...)
    Event.human_attribute_name(...)
  end

end
