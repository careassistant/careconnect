# frozen_string_literal: true

namespace :webhooks, constraints: {format: :json} do
  resources :facebook_pages, only: %i[index create]
end
