# frozen_string_literal: true

class ApplicationRecord < ActiveRecord::Base
  include Translation

  primary_abstract_class
  self.implicit_order_column = "created_at"
end
