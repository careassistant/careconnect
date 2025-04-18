# frozen_string_literal: true

module Administration
  class HomeController < BaseController
    # GET /administration/home/1 or /administration/home/1.json
    def show
      Rails.logger.debug message: "admin show controller"
    end
  end
end
