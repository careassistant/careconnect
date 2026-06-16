# frozen_string_literal: true

if Rails.env.test?
  Rails.application.config.session_store :cookie_store,
    key: "_care_connect_session"
else
  Rails.application.config.session_store :cache_store,
    key: "_care_connect_session",
    expire_after: 30.days
end
