# frozen_string_literal: true

module Api
  class StaffController < Api::BaseController
    before_action :set_staff, only: [:show, :update, :destroy]

    def index
      scope = Provider::Profile.order(:name)
      scope = scope.search(params[:q]) if params[:q].present?
      render json: scope.map { |p| staff_summary(p) }
    end

    def show
      render json: staff_detail(@staff)
    end

    def create
      staff = Provider::Profile.new(profile_params)
      ApplicationRecord.transaction do
        staff.save!
        upsert_contacts(staff)
      end
      render json: staff_detail(staff), status: :created
    rescue ActiveRecord::RecordInvalid => e
      render json: {errors: e.record.errors.full_messages}, status: :unprocessable_entity
    end

    def update
      ApplicationRecord.transaction do
        @staff.update!(profile_params)
        upsert_contacts(@staff)
      end
      render json: staff_detail(@staff)
    rescue ActiveRecord::RecordInvalid => e
      render json: {errors: e.record.errors.full_messages}, status: :unprocessable_entity
    end

    def destroy
      @staff.destroy!
      head :no_content
    end

    private

    def set_staff
      @staff = Provider::Profile.find(params[:id])
    rescue ActiveRecord::RecordNotFound
      render_error(:staff_not_found, :not_found)
    end

    def profile_params
      params.permit(:name, :status, :locale, :timezone, :commission_modifier)
    end

    def upsert_contacts(profile)
      upsert_contact(profile, "Contact::Email", :email, params[:email])
      upsert_contact(profile, "Contact::Number", :number, params[:phone])
      upsert_address(profile, params[:address])
    end

    def upsert_contact(profile, type, scope_method, value)
      return if value.nil?

      contact = profile.contacts.send(:"#{scope_method}s").primary.first
      if value.blank?
        contact&.destroy
      elsif contact
        contact.update!(identity: value)
      else
        profile.contacts.create!(type: type, identity: value, primary: true)
      end
    end

    def upsert_address(profile, value)
      return if value.nil?

      contact = profile.contacts.addresses.primary.first
      if value.blank?
        contact&.destroy
      elsif contact
        contact.full_address = value
        contact.save!
      else
        addr              = profile.contacts.build(type: "Contact::Address", primary: true)
        addr.full_address = value
        addr.save!
      end
    end

    def staff_summary(profile)
      {
        id: profile.id,
        code: profile.code,
        name: profile.name,
        status: profile.status
      }
    end

    def staff_detail(profile)
      {
        id: profile.id,
        code: profile.code,
        name: profile.name,
        status: profile.status,
        locale: profile.locale,
        timezone: profile.timezone,
        commission_modifier: profile.commission_modifier,
        email: profile.contacts.email&.identity,
        phone: profile.contacts.number&.identity,
        address: profile.contacts.address&.full_address
      }
    end
  end
end
