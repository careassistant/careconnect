# frozen_string_literal: true

module API
  class SessionsController < API::BaseController
    def summary
      render json: Calendar::Event.summary
    end
  end
end
