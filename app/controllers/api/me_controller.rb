# frozen_string_literal: true

module API
  class MeController < API::BaseController
    def show
      render json: {
        id: current_account.id,
        name: current_account.full_name,
        organizations: current_account.affiliations.by_recently_switched.map.with_index do |affiliate, _idx|
          {
            id: affiliate.hashid,
            roles: roles.select { |r| affiliate.roles.set?(r) },
            current: Organization.current == affiliate.organization,
            organization: affiliate.organization.name
          }
        end
      }
    end

    def update
      case params[:op]
      when "switch"
        op_switch
      end
    end

    private

    def op_switch
      affiliation = Affiliation.find_by_hashid(params.require(:id))
      raise ActiveRecord::RecordNotFound unless affiliation&.account_id == current_account.id

      affiliation.affiliated_organization.switch!
      head :no_content
    end

    def roles
      %i[owner admin user]
    end
  end
end
