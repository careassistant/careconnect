# frozen_string_literal: true

module Catalog
  class Service < ApplicationRecord
    audited
    acts_as_paranoid without_default_scope: true
    enum :status, { available: 0, unavailable: 1 }, default: :available

    monetize :price_cents

    validates :name, length: { in: 4..256, allow_blank: true, message: :invalid_length }
    validates :code, uniqueness: { case_sensitive: false, allow_blank: true }
  end
end
