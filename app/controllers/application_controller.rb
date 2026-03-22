# frozen_string_literal: true

class ApplicationController < ActionController::Base
  include BasicAuth
  # Only allow modern browsers supporting webp images, web push, badges, import maps, CSS nesting, and CSS :has.
  allow_browser versions: :modern

  delegate :current_tenant, to: :current_account

  protected

  def switch_tenant!
    current_tenant.switch!
  end

  def not_valid
    head :unprocessable_entity
  end

  def not_found
    head :not_found
  end

  def not_authorized
    head :unauthorized
  end
end
