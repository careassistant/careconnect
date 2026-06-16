# frozen_string_literal: true

module Accounts
  module Webauthn
    class SessionsController < ApplicationController
      def new
        options                      = WebAuthn::Credential.options_for_get
        session[:webauthn_challenge] = options.challenge
        render json: options
      end

      def create
        webauthn_credential = WebAuthn::Credential.from_get(params[:credential])
        identity            = Identity.webauthn_id.find_by!(identifier: webauthn_credential.id)

        webauthn_credential.verify(
          session[:webauthn_challenge],
          public_key: identity.public_key,
          sign_count: identity.sign_count
        )

        identity.update!(sign_count: webauthn_credential.sign_count)
        session.delete(:webauthn_challenge)

        user = identity.user
        unless user.active_for_authentication?
          render json: {error: "Account is inactive. Please sign in with your password."},
            status: :unprocessable_entity
          return
        end

        sign_in(:account, user)
        render json: {redirect_to: "/app"}, status: :ok
      rescue ActiveRecord::RecordNotFound
        render json: {error: "Biometric not recognised, please sign in with your password"},
          status: :not_found
      rescue WebAuthn::SignCountVerificationError
        render json: {error: "Authentication failed — please try again or use your password"},
          status: :unprocessable_entity
      rescue WebAuthn::Error => e
        render json: {error: e.message}, status: :unprocessable_entity
      end
    end
  end
end
