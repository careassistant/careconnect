# frozen_string_literal: true

namespace :webhooks, constraints: {format: :json} do

  # NOTE: account's facebook page endpoint
  # basically account customer chat, meant for scheduler assistant?
  resource :facebook_page, controller: :facebook_page, only: %i[show create]

  namespace :messenger do
    # NOTE: account chat to our own facebook page
    # meant for Operation Assistant AI bot
    resource :assistant, controller: :assistant, only: %w[show create]
  end
end
