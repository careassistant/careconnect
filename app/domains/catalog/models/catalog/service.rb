# frozen_string_literal: true

module Catalog
  class Service < ApplicationRecord
    include VectorEmbedding
    include CodeHashids

    audited
    acts_as_paranoid without_default_scope: true
    enum :status, {available: 0, unavailable: 1}, default: :available

    monetize :price_cents

    to_string :chat,
      locale: false,
      attributes: [
        :hashid,
        :name,
        :description,
        :price
      ]

    embedding_attributes(
      :name,
      :description
    )

    code_hashids_fields(
      :name,
      prefix: "SVC-"
    )

    validates :name, length: {in: 4..256, allow_blank: true, message: :invalid_length}
    validates :code, uniqueness: {case_sensitive: false, allow_blank: false}, presence: true
    validates :commission_rate, numericality: {in: 0..100}
    validates :max_commission_rate, numericality: {in: 0..100}

    def hashid = code

    def kind
      :service
    end

    def max_commission_amount
      price * (max_commission_rate / 100.0)
    end
  end
end
