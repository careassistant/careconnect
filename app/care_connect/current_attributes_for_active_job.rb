# frozen_string_literal: true

module CurrentAttributesForActiveJob
  extend ActiveSupport::Concern

  included do
    around_perform do |job, block|
      Current.account      = GlobalID.find(job.current_account_gid) if job.current_account_gid
      Current.organization = GlobalID.find(job.current_organization_gid) if job.current_organization_gid
      block.call
    end
  end

  def serialize
    super.merge(
      "current_account" => Current.account&.to_gid_param,
      "current_organization" => Current.organization&.to_gid_param
    )
  end

  def deserialize(job_data)
    super
    @current_account_gid      = job_data["current_account"]
    @current_organization_gid = job_data["current_organization"]
  end

  attr_reader :current_account_gid, :current_organization_gid
end
