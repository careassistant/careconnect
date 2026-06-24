# frozen_string_literal: true

module API
  class MeController < API::BaseController
    def show
      render json: {
        id:    current_account.id,
        name:  current_account.full_name,
        organizations: current_account.affiliations.by_recently_switched.map.with_index do |affiliate, idx|
          {
            id: affiliate.hashid,
            roles: roles.select { |r| affiliate.roles.set?(r) },
            current: Organization.current == affiliate.organization,
            organization: affiliate.organization.name
          }
        end
      }
    end

    private

    def roles
      %i[owner admin user]
    end
  end
end
