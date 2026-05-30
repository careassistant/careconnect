# frozen_string_literal: true

module API
  class BaseController < ApplicationController
    protect_from_forgery with: :exception
    before_action :authenticate_account!
    before_action :switch_tenant!, if: :account_signed_in?

    private

    def render_error(key, status, details: nil)
      payload           = {error: key}
      payload[:details] = details if details
      render json: payload, status: status
    end
  end
end
