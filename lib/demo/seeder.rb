# frozen_string_literal: true

require "factory_bot"
require "faker"
require "active_support/testing/time_helpers"

module Demo
  # Builds the demo dataset shared by db/seeds/development.rb and
  # Demo::OrganizationReseeder: catalog, named providers, a two-week
  # commission history, today's orders, attendance markers, guarantee
  # reconciliation, and queue/session lifecycle examples.
  class Seeder
    include FactoryBot::Syntax::Methods
    include ActiveSupport::Testing::TimeHelpers

    attr_reader :cashier_account

    def initialize(cashier_account:)
      @cashier_account = cashier_account
      self.class.ensure_factories_loaded!
    end

    # Outside the test env, nothing calls FactoryBot.find_definitions (that's
    # normally factory_bot_rails' Railtie, which only auto-requires in the
    # dev/test Gemfile group) — so `create(:customer_record)` etc. below would
    # raise KeyError: Factory not registered without this. Deferred to
    # instantiation time (not file-require time): .rake files load before
    # Rails' after_initialize callbacks fire, so calling this at require time
    # would race the dev/test Railtie's own find_definitions call and raise
    # FactoryBot::DuplicateDefinitionError.
    def self.ensure_factories_loaded!
      return if FactoryBot.factories.registered?(:customer_record)

      FactoryBot.definition_file_paths = [Rails.root.join("spec/factories")]
      FactoryBot.find_definitions
    end

    def call
      setup_cashier
      seed_background_customers
      seed_catalog
      seed_providers
      seed_commission_history
      seed_todays_orders
      seed_attendance_markers
      run_guarantee_reconciliation
      seed_queue_examples
      self
    end

    private

    def setup_cashier
      Current.cashier = Commerce::Cashier.open.find_by(account: cashier_account) ||
        create(:commerce_cashier, account: cashier_account)
    end

    def seed_background_customers
      create_list(:customer_record, 10)
    end

    # --- Catalog ----------------------------------------------------------------
    # Services carry a 40% commission_rate so attendants actually earn commission.
    # (commission_rate defaults to 0; max_commission_rate defaults to 40.)
    def seed_catalog
      @haircut       = create(:catalog_service, name: "Haircut", price: Money.new(200_00), commission_rate: 40)
      @face_massage  = create(:catalog_service, name: "Face massage", price: Money.new(150_00), commission_rate: 40)
      @hair_coloring = create(:catalog_service, name: "Hair coloring", price: Money.new(400_00), commission_rate: 40)
      create(:catalog_product, name: "Hair Gel", price: Money.new(100_00))
      create(:catalog_product, name: "Pomade", price: Money.new(350_00))
      create(:catalog_product, name: "Comb", price: Money.new(350_00))
      create(:catalog_product, name: "Shaving Cream", price: Money.new(150_00))
      create(:catalog_product, name: "Razer", price: Money.new(1_350_00))
    end

    # --- Named demo providers (commission_modifier 0 → clean 40%) ---------------
    def seed_providers
      @alice = create(:provider_profile, name: "Alice Cruz", commission_modifier: 0)   # earns < ₱500 → topped up
      @bob   = create(
        :provider_profile,
        name: "Bob Santos",
        commission_modifier: 0,
        daily_guarantee_minimum_cents: 50_00
      )                                          # earns ≥ ₱50 min → no top-up
      # flagged late → forfeits guarantee
      @carol = create(:provider_profile, name: "Carol Reyes", commission_modifier: 0)
      @dan   = create(:provider_profile, name: "Dan Lopez", commission_modifier: 0)   # marked unavailable (sick)
    end

    # A paid, attended service order with full session lifecycle.
    # Creates a Calendar::Event (occured), links it to the order via created_by,
    # then pays the invoice so Commission.generate_from fires.
    # Uses :create_overlapping_event context so multiple same-day sessions for the
    # same provider don't fail slot-availability validations.
    def attended_paid_order(provider:, service:, customer: nil)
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
    # rubocop:disable Metrics/MethodLength
    def seed_commission_history
      srand(20_260_626) # deterministic so re-seeding produces the same history

      history_customers = create_list(:customer_record, 20)
      history_services  = [@haircut, @face_massage, @hair_coloring]
      history_providers = [@alice, @bob, @carol, @dan]

      14.downto(1) do |days_ago|
        travel_to(days_ago.days.ago.beginning_of_day + rand(8..18).hours) do
          history_providers.each do |provider|
            rand(1..3).times do
              attended_paid_order(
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
    end
    # rubocop:enable Metrics/MethodLength

    # --- Today's demo orders (used by daily guarantee reconciliation) -----------
    def seed_todays_orders
      attended_paid_order(provider: @alice, service: @haircut)       # 200 × 40% = ₱80 commission
      attended_paid_order(provider: @bob, service: @hair_coloring)   # 400 × 40% = ₱160 commission
      attended_paid_order(provider: @carol, service: @haircut)       # 200 × 40% = ₱80 commission

      # An open, not-yet-paid checkout (awaiting the cashier).
      create(
        :commerce_order,
        :with_service_item,
        :checking_out,
        attendant: @dan,
        customer: create(:customer_record)
      )
    end

    # --- Attendance markers -----------------------------------------------------
    def seed_attendance_markers
      Calendar::Event.mark_late!(provider: @carol, date: Date.current)                          # late today
      Calendar::Schedule.mark_unavailable!(provider: @dan, reason: :sick, date: Date.current)   # off the floor today
    end

    # --- Daily guarantee reconciliation -----------------------------------------
    # Tops up on-time, rostered providers below their minimum. Expected:
    #   Alice → +₱420 guarantee (₱80 earned vs ₱500 min); Bob → none (₱160 ≥ ₱50);
    #   Carol → none (late); Dan → none (unavailable).
    def run_guarantee_reconciliation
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
    end

    # --- Queue / session lifecycle examples -------------------------------------
    # Reuse alice/bob (created AFTER reconciliation so these events don't affect
    # today's guarantee calculation). Carol can't hold queue events: her all-day
    # Late marker blocks Calendar::Event schedule-availability validation for the
    # rest of the day, so the finished-session example uses a dedicated provider.
    # rubocop:disable Metrics/MethodLength
    def seed_queue_examples
      # Queued (waiting): Alice has a walk-in customer waiting in her queue.
      Calendar::Event.enqueue!(
        customer: create(:customer_record, name: "Wendy Waiting"),
        provider: @alice,
        title: "Walk-in — waiting"
      )

      # In session: Bob is actively serving a customer.
      in_session_event = Calendar::Event.enqueue!(
        customer: create(:customer_record, name: "Ian Session"),
        provider: @bob,
        title: "Walk-in — in session"
      )
      Assistant::SessionOrchestrator.start_from_queue!(
        event: in_session_event, provider: @bob, services: [@haircut]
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
        event: finished_event, provider: eve, services: [@face_massage]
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
    end
    # rubocop:enable Metrics/MethodLength
  end
end
