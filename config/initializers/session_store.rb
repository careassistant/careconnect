# frozen_string_literal: true

Rails.application.config.session_store :cache_store,
  key: "_care_connect_session",
  expire_after: 30.days
