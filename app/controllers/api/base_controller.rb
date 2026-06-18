# frozen_string_literal: true

module API
  class BaseController < ApplicationController
    include ActionPolicy::Controller

    protect_from_forgery with: :exception
    before_action :authenticate_account!
    before_action :switch_tenant!, if: :account_signed_in?

    authorize :user, through: :current_account

    rescue_from ActionPolicy::Unauthorized do
      render json: {error: "forbidden"}, status: :forbidden
    end

    private

    def authenticate_account!
      unless account_signed_in?
        render json: {error: "unauthorized"}, status: :unauthorized
      end
      Current.account = current_account
    end

    def render_error(key, status, details: nil)
      payload           = {error: key}
      payload[:details] = details if details
      render json: payload, status: status
    end
  end
end
