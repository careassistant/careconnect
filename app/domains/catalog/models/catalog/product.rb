# frozen_string_literal: true

module Catalog
  class Product < ApplicationRecord
    include VectorEmbedding

    audited
    acts_as_paranoid without_default_scope: true
    enum :status, {available: 0, out_of_stock: 1}, default: :available

    monetize :price_cents
    embedding_attributes(
      :name,
      :description
    )

    validates :name, length: {in: 4..256, allow_blank: true, message: :invalid_length}
    validates :code, uniqueness: {case_sensitive: false, allow_blank: true}
    validates :sku, uniqueness: {case_sensitive: false, allow_blank: false}, presence: true
    validates :commission_rate, numericality: {in: 0..100}
    validates :max_commission_rate, numericality: {in: 0..100}

    def kind
      :product
    end

    def max_commission_amount
      price * (max_commission_rate / 100.0)
    end
  end
end
