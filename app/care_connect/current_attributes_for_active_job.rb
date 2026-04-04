# frozen_string_literal: true

module CurrentAttributesForActiveJob
  extend ActiveSupport::Concern

  class_methods do
    def execute(job_data)
      Current.account = GlobalID.find(job_data['current_account'])
      Current.organization = GlobalID.find(job_data['current_organization'])
      super
    end
  end

  def serialize
    super.merge(
      'current_account' => Current.account&.to_gid_param,
      'current_organization' => Current.organization&.to_gid_param
    )
  end
end
