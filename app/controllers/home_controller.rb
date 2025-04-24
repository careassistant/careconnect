# frozen_string_literal: true

class HomeController < ApplicationController
  layout "blank", only: %i[index]

  def index
  end

  def privacy_policy
  end
end
