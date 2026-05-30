# frozen_string_literal: true

class ApplicationPolicy < ActionPolicy::Base
  private

  def admin?
    user.roles.set?(:admin) || user.roles.set?(:owner)
  end
end
