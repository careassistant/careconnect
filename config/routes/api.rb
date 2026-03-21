# frozen_string_literal: true

namespace :api do
  namespace :assistant do
    resources :messages, only: [:index]
  end
end
