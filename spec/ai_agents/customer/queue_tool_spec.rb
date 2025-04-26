# frozen_string_literal: true

require "rails_helper"

RSpec.describe Customer::QueueTool, type: :tool do
  let(:queue_tool) { described_class.new(conversation: conversation) }
  let!(:account) { create(:account) }
  let!(:org) { account.organizations.first }
  let!(:pros) { create_list(:provider_profile, 2) }
  let(:pro) { pros.first }
  let!(:customer) { create(:customer_record) }
  let!(:conversation) { create(:conversation_record, owner: account) }

  let!(:working_hours) do
    org.working_hours.setup_default_working_hours
    org.working_hours
  end

  let(:timezone) { org.timezone }
  let(:holidays) { org.schedules.on(Time.zone.now.beginning_of_day).map(&:upcoming_date) }

  let(:current_working_hour) { '9am' }

  around(:example, :within_working_hours) do |example|
    WorkingHourSchedule::AvailableSchedule.new(
      working_hours: working_hours,
      timezone: timezone,
      holidays: holidays
    ).eval do
      travel_to WorkingHours.advance_to_working_time(Chronic.parse(current_working_hour, now: Time.zone.now)) do
        example.run
      end
    end
  end

  around(:example, :outside_working_hours) do |example|
    travel_to Chronic.parse(current_working_hour, now: Time.zone.now) do
      example.run
    end
  end

  describe "#queue_to_any_pros" do
    it "queues a customer to any available pros", :within_working_hours do
      expect do
        queue_tool.queue_to_any_pros(customer_code: customer.code)
      end.to change { org.events.list(customer: customer).any? }.to(be_truthy)
    end

    context "when outside working hour", :outside_working_hours do
      let(:current_working_hour) { '6am' }

      it "queues a customer to any available pros" do
        expect do
          queue_tool.queue_to_any_pros(customer_code: customer.code)
          customer.reload
        end.to change { org.events.list(customer: customer).any? }.to(be_truthy)
          .and change(customer, :booked_events).to(be_any)
      end
    end

    context "when there is no working hours available" do
      before { org.working_hours.delete_all }

      it "fails for invalid booking time" do
        expect(queue_tool.queue_to_any_pros(customer_code: customer.code)).to include('Failure')
      end
    end
  end

  describe "#queue_to_pro", :within_working_hours do
    it "queues a customer to a specific pro" do
      expect do
        queue_tool.queue_to_pro(customer_code: customer.code, profile_code: pro.code)
      end.to change { pro.events.list(customer: customer).any? }.to(be_truthy)
    end
  end

  describe "#waiting_list", :within_working_hours do
    let!(:booked_customer_any_pro) do
      create(
        :calendar_event,
        :queued_customer,
        owner: org
      )
    end

    let!(:booked_customer_to_pro) do
      create(
        :calendar_event,
        :queued_customer,
        owner: pro
      )
    end

    subject(:list_all) { queue_tool.waiting_list }
    subject(:list_customer_name) { queue_tool.waiting_list(customer_name: booked_customer_to_pro.customer.full_name) }
    subject(:list_customer_code) { queue_tool.waiting_list(customer_code: booked_customer_any_pro.customer.code) }

    it "shows the queued customers for the day" do
      [booked_customer_to_pro, booked_customer_any_pro].each do |booked|
        expect(list_all).to include(booked.customer.code)
      end
      expect(list_customer_name).to include(booked_customer_to_pro.customer.full_name)
      expect(list_customer_code).to include(booked_customer_any_pro.customer.full_name)
    end
  end

  describe "#in_session_list", :within_working_hours do
    let!(:booked_customer_any_pro) do
      create(
        :calendar_event,
        :queued_customer,
        owner: org
      ).tap(&:status_in_session!)
    end

    let!(:booked_customer_to_pro) do
      create(
        :calendar_event,
        :queued_customer,
        :in_session,
        owner: pro
      ).tap(&:status_in_session!)
    end

    subject { queue_tool.in_session_list }

    it "shows customers currently in session" do
      expect(subject).to include(booked_customer_to_pro.customer.full_name)
      expect(subject).to include(booked_customer_any_pro.customer.full_name)
    end
  end

  describe "#available_idle_pros", :within_working_hours do
    let!(:booked_customer_to_pro) do
      create(
        :calendar_event,
        :queued_customer,
        :in_session,
        owner: pro
      ).tap(&:status_in_session!)
    end

    subject { queue_tool.available_idle_pros }

    it "shows available idle providers" do
      expect(subject).not_to include(booked_customer_to_pro.owner.full_name)
      expect(subject).to include(pros.last.full_name)
    end
  end

  describe "#all_pros", :within_working_hours do
    let!(:booked_customer_to_pro) do
      create(
        :calendar_event,
        :queued_customer,
        :in_session,
        owner: pro
      ).tap(&:status_in_session!)
    end

    subject { queue_tool.all_pros }

    it "shows all providers" do
      expect(subject).to include(booked_customer_to_pro.owner.full_name)
      expect(subject).to include(pros.last.full_name)
    end
  end

  describe "#serve_customer", :within_working_hours do
    let!(:booked_customer_any_pro) do
      create(
        :calendar_event,
        :queued_customer,
        owner: org
      )
    end

    it "serves a queued customer" do
      expect do
        queue_tool.serve_customer(
          queue_id: booked_customer_any_pro.queue_id,
          profile_code: pro.code,
          professional_service: "Consultation"
        )
        booked_customer_any_pro.reload
      end.to change { queue_tool.in_session_list }.to(include(booked_customer_any_pro.queue_id))
        .and change(booked_customer_any_pro, :owner).to(pro)
    end
  end

  describe "#end_session", :within_working_hours do
    let!(:booked_customer_to_pro) do
      create(
        :calendar_event,
        :queued_customer,
        :in_session,
        owner: pro,
        starts_at: 2.minutes.ago
      ).tap(&:status_in_session!)
    end

    it "ends a customer session" do
      expect do
        queue_tool.end_session(queue_id: booked_customer_to_pro.queue_id)
        booked_customer_to_pro.reload
      end.to change(booked_customer_to_pro, :status_occured?).to(be_truthy)
    end
  end
end
