# frozen_string_literal: true

module Calendar
  # NOTE: not sure if we need this
  class Attendee < ApplicationRecord
    belongs_to :event
    belongs_to :participant, polymorphic: true

    def full_name
      participant&.full_name
    end
  end
end
