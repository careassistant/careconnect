# frozen_string_literal: true

# This file should ensure the existence of records required to run the application in every environment (production,
# development, test). The code here should be idempotent so that it can be executed at any point in every environment.
# The data can then be loaded with the bin/rails db:seed command (or created alongside the database with db:setup).
#
# Example:
#
#   ["Action", "Comedy", "Drama", "Horror"].each do |genre_name|
#     MovieGenre.find_or_create_by!(name: genre_name)
#   end
require "factory_bot"

include FactoryBot::Syntax::Methods

# NOTE: run rails db:seed:replant # to clear tables
Rails.logger.level = :info

# on public tenant setup facebook page
# MessengerAssistant::FacebookPage.new.setup_get_started if Organization.public?

org = Organization.find_or_initialize_by(name: "Acme", tenant_name: "acme-dev-01")
if org.new_record?
  begin
    Apartment::Tenant.drop(org.tenant_name)
  rescue Apartment::TenantNotFound
  end
  org.save!(context: :create_tenant)
  email, password, = Admin.register("su@helloassistant.care")
  ap "--------------------------------------"
  ap "Admin User"
  ap "--------------------------------------"
  puts email.yellow
  puts password.purple
  ap "--------------------------------------"
  # WARN: for replant, most likely that the org a new record
  # we return immediately after, db:seed will automatically be called again
  return
end

# NOTE: confirmed account
account = create(
  :account,
  skip_confirmation: true,
  name: "foo bar",
  email: "account@example.com",
  password: "c@r3C0nnect"
)
ap "--------------------------------------"
ap "Confirmed Account"
ap "--------------------------------------"
account.skip_confirmation!
account.roles.set!(:admin)
account.save!
puts account.email.yellow
puts account.password.purple
ap "--------------------------------------"

# NOTE: unconfirmed account
account = create(:account, email: "unconfirmed@example.com")
ap "--------------------------------------"
ap "Unconfirmed Account"
ap "--------------------------------------"
puts account.email.yellow
puts account.confirmation_token.to_s.purple
ap "--------------------------------------"

org.switch!

create_list(:customer_record, 10)

# ap "--------------------------------------"
# ap "Organization messenger_demo string"
# ap "--------------------------------------"
# create(:conversation_record, owner: create(:account))
# puts Organization.current.to_signed_global_id(expires_in: 12.months, for: 'messenger_demo').to_s.purple
# ap "--------------------------------------"

# --- Catalog ----------------------------------------------------------------
# Services carry a 40% commission_rate so attendants actually earn commission.
# (commission_rate defaults to 0; max_commission_rate defaults to 40.)
haircut       = create(:catalog_service, name: "Haircut", price: Money.new(200_00), commission_rate: 40)
face_massage  = create(:catalog_service, name: "Face massage", price: Money.new(150_00), commission_rate: 40)
hair_coloring = create(:catalog_service, name: "Hair coloring", price: Money.new(400_00), commission_rate: 40)
create(:catalog_product, name: "Hair Gel", price: Money.new(100_00))
create(:catalog_product, name: "Pomade", price: Money.new(350_00))
create(:catalog_product, name: "Comb", price: Money.new(350_00))
create(:catalog_product, name: "Shaving Cream", price: Money.new(150_00))
create(:catalog_product, name: "Razer", price: Money.new(1_350_00))

cashier = create(:commerce_cashier)

# --- Named demo providers (commission_modifier 0 → clean 40%) ---------------
alice = create(:provider_profile, name: "Alice Cruz", commission_modifier: 0)   # earns < ₱500 → topped up
bob   = create(
  :provider_profile,
  name: "Bob Santos",
  commission_modifier: 0,
  daily_guarantee_minimum_cents: 50_00
)                                          # earns ≥ ₱50 min → no top-up
carol = create(:provider_profile, name: "Carol Reyes", commission_modifier: 0)   # flagged late → forfeits guarantee
dan   = create(:provider_profile, name: "Dan Lopez", commission_modifier: 0)   # marked unavailable (sick)

# Helper: a paid, attended service order → generates a debit Commission on payment.
# Orders MUST have an attendant (Commission.generate_from skips orders without one),
# and the invoice must be :issued before payment can transition it to :paid.
attended_paid_order = lambda do |provider:, service:|
  order = build(:commerce_order, attendant: provider, customer: create(:customer_record), cashier: cashier)
  order.line_items.build(
    kind: :service,
    description: service.name,
    unit_price: service.price,
    unit_qty: 1,
    catalog_item: service
  )
  order.save!
  order.update_columns(status: "checking_out", checking_out_at: Time.current)
  order.save!

  invoice = Commerce::Order.where(id: order.id).issue_invoice.dispatch_inbound
  invoice.cashier = cashier
  invoice.transition_to!(:issued)   # draft → issued
  invoice.payments.in_full_cash!    # → on_paid → Commission.generate_from
  order
end

attended_paid_order.call(provider: alice, service: haircut)        # 200 × 40% = ₱80 commission
attended_paid_order.call(provider: bob, service: hair_coloring)  # 400 × 40% = ₱160 commission
attended_paid_order.call(provider: carol, service: haircut)        # 200 × 40% = ₱80 commission

# An open, not-yet-paid checkout (awaiting the cashier).
create(
  :commerce_order,
  :with_service_item,
  :checking_out,
  attendant: dan,
  customer: create(:customer_record),
  cashier: cashier
)

# --- Attendance markers -----------------------------------------------------
Calendar::Event.mark_late!(provider: carol, date: Date.current)                          # late today
Calendar::Schedule.mark_unavailable!(provider: dan, reason: :sick, date: Date.current)   # off the floor today

# --- Daily guarantee reconciliation -----------------------------------------
# Tops up on-time, rostered providers below their minimum. Expected:
#   Alice → +₱420 guarantee (₱80 earned vs ₱500 min); Bob → none (₱160 ≥ ₱50);
#   Carol → none (late); Dan → none (unavailable).
Commerce::GuaranteeReconciliation.call(date: Date.current)

ap "--------------------------------------"
ap "Daily guarantee commissions"
ap "--------------------------------------"
Commerce::Commission.where(guarantee: true).find_each do |g|
  puts "#{g.recipient.full_name}: #{g.commission_amount.format} guarantee".yellow
end
ap "--------------------------------------"

# --- Queue / session lifecycle examples -------------------------------------
# Created AFTER reconciliation so these providers aren't swept into the guarantee.
queue_pro   = create(:provider_profile, name: "Quincy Queue")
session_pro = create(:provider_profile, name: "Selena Session")
finish_pro  = create(:provider_profile, name: "Felix Finish")

# Queued (waiting): an upcoming queue entry, no session yet.
Calendar::Event.enqueue!(
  customer: create(:customer_record, name: "Wendy Waiting"),
  provider: queue_pro,
  title: "Walk-in — waiting"
)

# In session: queued then started with a service order.
in_session_event = Calendar::Event.enqueue!(
  customer: create(:customer_record, name: "Ian Session"),
  provider: session_pro,
  title: "Walk-in — in session"
)
Assistant::SessionOrchestrator.start_from_queue!(
  event: in_session_event, provider: session_pro, services: [haircut]
)

# Finished: started then finished (event → occured, order completed).
finished_event   = Calendar::Event.enqueue!(
  customer: create(:customer_record, name: "Fred Finished"),
  provider: finish_pro,
  title: "Walk-in — finished"
)
finished_session = Assistant::SessionOrchestrator.start_from_queue!(
  event: finished_event, provider: finish_pro, services: [face_massage]
)
Assistant::SessionOrchestrator.finish!(event: finished_session[:event])

ap "--------------------------------------"
ap "Seeded sessions: 1 waiting, 1 in-session, 1 finished"
ap "--------------------------------------"
