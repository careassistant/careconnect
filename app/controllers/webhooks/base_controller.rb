# frozen_string_literal: true

module Webhooks
  class BaseController < ApplicationController
    # rescue_from JWT::VerificationError,  with: :not_authorized
    # rescue_from JWT::DecodeError,        with: :not_authorized
    # rescue_from JWT::ExpiredSignature,   with: :not_authorized

    rescue_from ActionController::ParameterMissing, with: :not_valid

    rescue_from ActiveRecord::RecordNotFound, with: :not_found
  end
end
