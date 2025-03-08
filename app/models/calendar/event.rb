# frozen_string_literal: true

module Calendar
  class Event < ApplicationRecord
    belongs_to :owner, polymorphic: true
    has_many :attendees
  end
end
