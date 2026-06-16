# frozen_string_literal: true

WebAuthn.configure do |config|
  config.allowed_origins = [ENV.fetch("WEBAUTHN_ORIGIN", "http://localhost:3000")]
  config.rp_name = "Care Connect"
  config.rp_id = ENV.fetch("WEBAUTHN_RP_ID", "localhost")
end
