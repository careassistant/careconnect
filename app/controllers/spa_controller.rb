# frozen_string_literal: true

class SPAController < ApplicationController
  layout "spa"
  before_action :authenticate_account!

  def index; end
end
