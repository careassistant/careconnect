# frozen_string_literal: true

class ApplicationRecord < ActiveRecord::Base
  include Translation

  primary_abstract_class
  self.implicit_order_column = "created_at"

  class << self
    # WARN: technically events publish happens during the lifecycle of the object model 
    def events(publisher)
      define_method(:events) { publisher }
    end
  end
end
