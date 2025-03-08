# frozen_string_literal: true

module Calendar
  class Attendee < ApplicationRecord
    belongs_to :event
    belongs_to :participant, polymorphic: true
  end
end
