# frozen_string_literal: true

class Identity < ApplicationRecord
  enum medium: [
    :messenger,
    :instragram,
    :gmail,
    :apple
  ], _suffix: :id

  belongs_to :user, polymorphic: true
end
