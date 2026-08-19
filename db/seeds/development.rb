# frozen_string_literal: true

require "factory_bot"
require "active_support/testing/time_helpers"
require Rails.root.join("lib/demo/seeder")

# rubocop:disable Style/MixinUsage
include FactoryBot::Syntax::Methods
include ActiveSupport::Testing::TimeHelpers
# rubocop:enable Style/MixinUsage

# factory_bot_rails is `require: false` in the Gemfile, so its Railtie never
# auto-registers factories here — without this, `create(:account, ...)` below
# raises KeyError: Factory not registered.
Demo::Seeder.ensure_factories_loaded!

# NOTE: confirmed account
account         = Account.find_or_initialize_by(email: "account@example.com")
if account.new_record?
  account     = create(
    :account,
    skip_confirmation: true,
    name: "foo bar",
    email: "account@example.com",
    password: "c@r3C0nnect"
  )
  account.skip_confirmation!
  org         = Organization.find_by!(tenant_name: Apartment::Tenant.current)
  affiliation = Affiliation.find_or_create_by!(account: account, organization: org)
  affiliation.roles.set!(:admin)
  account.save!
end
# rubocop:disable Rails/Output
ap "--------------------------------------"
ap "Confirmed Account"
ap "--------------------------------------"
puts account.email.yellow
puts "c@r3C0nnect".purple
ap "--------------------------------------"
# rubocop:enable Rails/Output
cashier_account = account

# NOTE: unconfirmed account
account         = Account.find_by(email: "unconfirmed@example.com") ||
  create(:account, email: "unconfirmed@example.com")
# rubocop:disable Rails/Output
ap "--------------------------------------"
ap "Unconfirmed Account"
ap "--------------------------------------"
puts account.email.yellow
puts account.confirmation_token.to_s.purple
ap "--------------------------------------"
# rubocop:enable Rails/Output

Demo::Seeder.new(cashier_account: cashier_account).call
