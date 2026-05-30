# frozen_string_literal: true

module API
  class MeController < API::BaseController
    def show
      affiliation = Organization.current.affiliations.find_by!(account: current_account)
      roles       = %i[owner admin user].select { |r| affiliation.roles.set?(r) }
      render json: {
        id:    current_account.id,
        name:  current_account.full_name,
        roles: roles
      }
    end
  end
end
