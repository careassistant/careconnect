# frozen_string_literal: true

module Api
  class BaseController < ApplicationController
    protect_from_forgery with: :exception
    before_action :authenticate_account!
    before_action :switch_tenant!, if: :account_signed_in?
  end
end
