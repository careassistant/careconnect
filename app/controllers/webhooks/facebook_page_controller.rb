# frozen_string_literal: true

class Webhooks::FacebookPageController < ApplicationController

  def index
    if params.require('hub.mode') == VERIFICATION_MODE && params.require('hub.verify_token') == verification_token
      render plain: params.require('hub.challenge'), content_type: 'text/plain'
      return
    end

    not_authorized
  end

end
