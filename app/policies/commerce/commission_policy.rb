# frozen_string_literal: true

module Commerce
  class CommissionPolicy < ApplicationPolicy
    def create? = admin?
    def destroy? = admin?
  end
end
