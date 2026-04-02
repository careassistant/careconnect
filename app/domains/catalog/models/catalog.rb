# frozen_string_literal: true

module Catalog
  module_function

  def table_name_prefix
    "catalog_"
  end

  def service
    Service
  end

  def product
    Product
  end
end
