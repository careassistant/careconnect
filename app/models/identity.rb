# frozen_string_literal: true

class Identity < ApplicationRecord
  enum :medium, {messenger: 0, instragram: 1, gmail: 2, apple: 3}, suffix: :id

  belongs_to :user, polymorphic: true
end
