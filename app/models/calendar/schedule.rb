# frozen_string_literal: true

module Calendar
  class Schedule < ApplicationRecord
    belongs_to :owner, polymorphic: true

    enum status: [
      :open,
      :holiday,
      :out_of_office,
      :sick,
      :closed
    ]
  end
end
