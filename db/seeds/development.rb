# frozen_string_literal: true

require "factory_bot"

# rubocop:disable Style/MixinUsage
include FactoryBot::Syntax::Methods
# rubocop:enable Style/MixinUsage

# NOTE: confirmed account
account = Account.find_or_initialize_by(email: "account@example.com")
if account.new_record?
  account = create(
    :account,
    skip_confirmation: true,
    name: "foo bar",
    email: "account@example.com",
    password: "c@r3C0nnect"
  )
  account.skip_confirmation!
  org = Organization.find_by!(tenant_name: Apartment::Tenant.current)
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
Current.cashier = Commerce::Cashier.open.find_by(account: account) ||
  create(:commerce_cashier, account: account)

# NOTE: unconfirmed account
account = Account.find_by(email: "unconfirmed@example.com") ||
  create(:account, email: "unconfirmed@example.com")
# rubocop:disable Rails/Output
ap "--------------------------------------"
ap "Unconfirmed Account"
ap "--------------------------------------"
puts account.email.yellow
puts account.confirmation_token.to_s.purple
ap "--------------------------------------"
# rubocop:enable Rails/Output

create_list(:customer_record, 10)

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
  order = build(:commerce_order, attendant: provider, customer: create(:customer_record))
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
  customer: create(:customer_record)
)

# --- Attendance markers -----------------------------------------------------
Calendar::Event.mark_late!(provider: carol, date: Date.current)                          # late today
Calendar::Schedule.mark_unavailable!(provider: dan, reason: :sick, date: Date.current)   # off the floor today

# --- Daily guarantee reconciliation -----------------------------------------
# Tops up on-time, rostered providers below their minimum. Expected:
#   Alice → +₱420 guarantee (₱80 earned vs ₱500 min); Bob → none (₱160 ≥ ₱50);
#   Carol → none (late); Dan → none (unavailable).
Commerce::GuaranteeReconciliation.call(date: Date.current)

# rubocop:disable Rails/Output
ap "--------------------------------------"
ap "Daily guarantee commissions"
ap "--------------------------------------"
Commerce::Commission.where(guarantee: true).find_each do |g|
  puts "#{g.recipient.full_name}: #{g.commission_amount.format} guarantee".yellow
end
ap "--------------------------------------"
# rubocop:enable Rails/Output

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

# rubocop:disable Rails/Output
ap "--------------------------------------"
ap "Seeded sessions: 1 waiting, 1 in-session, 1 finished"
ap "--------------------------------------"
# rubocop:enable Rails/Output
