# frozen_string_literal: true

module Accounts
  module Webauthn
    class RegistrationsController < ApplicationController
      before_action :authenticate_account!
      around_action :with_tenant, if: :account_signed_in?

      def index
        credentials = current_account.identities.webauthn_id.map do |identity|
          {
            id: identity.identifier,
            device_name: identity.device_name,
            created_at: identity.created_at
          }
        end
        render json: credentials
      end

      def new
        options = WebAuthn::Credential.options_for_create(
          user: {
            id: Base64.urlsafe_encode64(current_account.id.to_s, padding: false),
            name: current_account.email
          },
          exclude: current_account.identities.webauthn_id.pluck(:identifier)
        )
        session[:webauthn_challenge] = options.challenge
        render json: options
      end

      def create
        webauthn_credential = WebAuthn::Credential.from_create(params[:credential])
        webauthn_credential.verify(session[:webauthn_challenge])
        session.delete(:webauthn_challenge)

        current_account.identities.create!(
          medium: :webauthn,
          identifier: webauthn_credential.id,
          public_key: webauthn_credential.public_key,
          sign_count: webauthn_credential.sign_count,
          device_name: params[:device_name].presence
        )

        render json: {status: "ok"}, status: :created
      rescue WebAuthn::Error => e
        render json: {error: e.message}, status: :unprocessable_entity
      end

      def destroy
        identity = current_account.identities.webauthn_id.find_by!(identifier: params[:id])
        identity.destroy!
        head :no_content
      rescue ActiveRecord::RecordNotFound
        not_found
      end

      private

      def with_tenant(&)
        Apartment::Tenant.switch(current_account.current_tenant.tenant_name, &)
      end
    end
  end
end
