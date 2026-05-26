# frozen_string_literal: true

module Api
  class SessionsController < Api::BaseController
    def summary
      render json: Calendar::Event.summary
    end
  end
end
