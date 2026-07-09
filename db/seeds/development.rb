# frozen_string_literal: true

require "factory_bot"
require "active_support/testing/time_helpers"

# rubocop:disable Style/MixinUsage
include FactoryBot::Syntax::Methods
include ActiveSupport::Testing::TimeHelpers
# rubocop:enable Style/MixinUsage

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
Current.cashier = Commerce::Cashier.open.find_by(account: account) ||
  create(:commerce_cashier, account: account)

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

# Helper: a paid, attended service order with full session lifecycle.
# Creates a Calendar::Event (occured), links it to the order via created_by,
# then pays the invoice so Commission.generate_from fires.
# Uses :create_overlapping_event context so multiple same-day sessions for the
# same provider don't fail slot-availability validations.
attended_paid_order = lambda do |provider:, service:, customer: nil|
  customer ||= create(:customer_record)

  # Random session length, kept under 1 hour so today's occured windows never
  # cover the `now + 1h` ends_at of the in-session walk-in seeded further down
  # (Calendar::Event#verify_schedule_availability would reject it otherwise).
  event = Calendar::Event.new(
    customer: customer,
    owner: provider,
    starts_at: Time.zone.now,
    ends_at: rand(20..55).minutes.from_now,
    title: service.name,
    status: :occured
  )
  event.save!(context: :create_overlapping_event)

  order = build(:commerce_order, attendant: provider, customer: customer, created_by: event)
  order.line_items.build(
    kind: :service,
    description: service.name,
    unit_price: service.price,
    unit_qty: 1,
    catalog_item: service
  )
  order.save!
  order.update_columns(status: "checking_out", checking_out_at: Time.current)

  invoice = Commerce::Order.where(id: order.id).issue_invoice.dispatch_inbound
  # NOTE: dispatch_inbound already calls issued! internally and stamps order.invoice_id.
  # in_full_cash! flips invoice → paid → on_paid → Commission.generate_from.
  # transition_to!(:completed) stamps the order as done; on_completed returns early
  # because invoice_id is already set (idempotency guard in Order#on_completed).
  invoice.payments.in_full_cash!
  order.reload.transition_to!(:completed)
  order
end

# --- Two-week commission history (alice, bob, carol, dan) -------------------
# Builds realistic payout data so the commission payout UI has something to
# work with out of the box.  Each provider earns 1-3 sessions per day across
# the past 14 days; sessions are spread over haircut/face_massage/hair_coloring
# so the outstanding totals vary.  A small customer pool is reused to keep
# the customer table tidy.
srand(20_260_626) # deterministic so re-seeding produces the same history

history_customers = create_list(:customer_record, 20)
history_services  = [haircut, face_massage, hair_coloring]
history_providers = [alice, bob, carol, dan]

14.downto(1) do |days_ago|
  travel_to(days_ago.days.ago.beginning_of_day + rand(8..18).hours) do
    history_providers.each do |provider|
      rand(1..3).times do
        attended_paid_order.call(
          provider: provider,
          service: history_services.sample,
          customer: history_customers.sample
        )
      end
    end
  end
end

# rubocop:disable Rails/Output
ap "--------------------------------------"
ap "Two-week commission history seeded"
ap "--------------------------------------"
history_providers.each do |p|
  outstanding = Commerce::Commission.debit
    .where(recipient: p).where.not(status: :cancelled)
    .select { |c| c.remaining_amount.positive? }
    .sum(Money.new(0, "PHP"), &:remaining_amount)
  puts "#{p.name}: #{outstanding.format} outstanding".yellow
end
ap "--------------------------------------"
# rubocop:enable Rails/Output

# --- Today's demo orders (used by daily guarantee reconciliation) -----------
attended_paid_order.call(provider: alice, service: haircut)       # 200 × 40% = ₱80 commission
attended_paid_order.call(provider: bob, service: hair_coloring)   # 400 × 40% = ₱160 commission
attended_paid_order.call(provider: carol, service: haircut)       # 200 × 40% = ₱80 commission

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
# Reuse alice/bob (created AFTER reconciliation so these events don't affect
# today's guarantee calculation). Carol can't hold queue events: her all-day
# Late marker blocks Calendar::Event schedule-availability validation for the
# rest of the day, so the finished-session example uses a dedicated provider.

# Queued (waiting): Alice has a walk-in customer waiting in her queue.
Calendar::Event.enqueue!(
  customer: create(:customer_record, name: "Wendy Waiting"),
  provider: alice,
  title: "Walk-in — waiting"
)

# In session: Bob is actively serving a customer.
in_session_event = Calendar::Event.enqueue!(
  customer: create(:customer_record, name: "Ian Session"),
  provider: bob,
  title: "Walk-in — in session"
)
Assistant::SessionOrchestrator.start_from_queue!(
  event: in_session_event, provider: bob, services: [haircut]
)

# Finished: Eve just wrapped up a session (event → occured, order checked out).
# Created after reconciliation on purpose — she has no guarantee row and no
# other events, so any randomized session length passes schedule validation.
eve = create(:provider_profile, name: "Eve Tan", commission_modifier: 0)

finished_event   = Calendar::Event.enqueue!(
  customer: create(:customer_record, name: "Fred Finished"),
  provider: eve,
  title: "Walk-in — finished"
)
finished_session = Assistant::SessionOrchestrator.start_from_queue!(
  event: finished_event, provider: eve, services: [face_massage]
)
# Finish "in the future" so the occured event gets a random session duration.
travel_to(rand(20..75).minutes.from_now) do
  Assistant::SessionOrchestrator.finish!(event: finished_session[:event])
end

# rubocop:disable Rails/Output
ap "--------------------------------------"
ap "Seeded sessions: 1 waiting, 1 in-session, 1 finished"
ap "--------------------------------------"
# rubocop:enable Rails/Output
