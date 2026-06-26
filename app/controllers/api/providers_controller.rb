# frozen_string_literal: true

module API
  class ProvidersController < API::BaseController
    before_action :set_provider, only: [:show, :update, :destroy]

    def index
      scope = Provider::Profile.order(:name)
      scope = scope.search(params[:q]) if params[:q].present?
      render json: scope.map { |p| provider_summary(p) }
    end

    def show
      render json: provider_detail(@provider)
    end

    def create
      provider = Provider::Profile.new(profile_params)
      ApplicationRecord.transaction do
        provider.save!
        upsert_contacts(provider)
      end
      ::Assistant::BroadcastOnSubscribeJob.perform_later
      render json: provider_detail(provider), status: :created
    rescue ActiveRecord::RecordInvalid => e
      render json: {errors: e.record.errors.full_messages}, status: :unprocessable_entity
    end

    def update
      ApplicationRecord.transaction do
        @provider.update!(profile_params)
        upsert_contacts(@provider)
      end
      ::Assistant::BroadcastOnSubscribeJob.perform_later
      render json: provider_detail(@provider)
    rescue ActiveRecord::RecordInvalid => e
      render json: {errors: e.record.errors.full_messages}, status: :unprocessable_entity
    end

    def destroy
      @provider.destroy!
      ::Assistant::BroadcastOnSubscribeJob.perform_later
      head :no_content
    end

    private

    def set_provider
      @provider = Provider::Profile.find_by!(code: params[:id])
    rescue ActiveRecord::RecordNotFound
      render_error(:provider_not_found, :not_found)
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

    def provider_summary(profile)
      {
        id: profile.code,
        code: profile.code,
        name: profile.name,
        status: profile.status
      }
    end

    def provider_detail(profile)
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
