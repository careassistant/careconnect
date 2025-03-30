# frozen_string_literal: true

module Provider
  module_function

  extend ActiveModel::Translation

  def table_name_prefix
    "provider_"
  end

  def t(...)
    Profile.human_attribute_name(...)
  end

  def l(...)
    I18n.l(...)
  end
end
