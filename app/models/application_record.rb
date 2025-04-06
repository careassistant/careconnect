# frozen_string_literal: true

class ApplicationRecord < ActiveRecord::Base
  primary_abstract_class
  self.implicit_order_column = "created_at"

  class << self
    def t(...)
      human_attribute_name(...)
    end
  end
end
