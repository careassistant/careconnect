# frozen_string_literal: true

WebAuthn.configure do |config|
  config.allowed_origins = [Rails.application.credentials.dig(:webauthn, :origin) || "http://localhost:3000"]
  config.rp_name = "Care Connect"
  config.rp_id = Rails.application.credentials.dig(:webauthn, :rp_id) || "localhost"
end
