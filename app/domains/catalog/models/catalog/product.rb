# frozen_string_literal: true

module Catalog
  class Product < ApplicationRecord
    include VectorEmbedding

    audited
    acts_as_paranoid without_default_scope: true
    enum :status, { available: 0, out_of_stock: 1 }, default: :available

    monetize :price_cents
    embedding_attributes(
      :name,
      :description
    )

    validates :name, length: { in: 4..256, allow_blank: true, message: :invalid_length }
    validates :code, uniqueness: { case_sensitive: false, allow_blank: true }
  end
end
