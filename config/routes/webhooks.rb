# frozen_string_literal: true

namespace :webhooks, constraints: {format: :json} do
  namespace :messenger do
    # NOTE: account chat to our own facebook page
    # meant for Operation Assistant AI bot
    resource :assistant, controller: :assistant, only: %w[show create]
  end
end
