# frozen_string_literal: true

class SPAController < ApplicationController
  layout "spa"
  before_action :authenticate_account!
  before_action :switch_tenant!, if: :account_signed_in?

  def index; end
end
