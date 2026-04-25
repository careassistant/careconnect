# frozen_string_literal: true

require "rails_helper"

RSpec.describe Calendar::SubAgentTool, type: :model do
  let!(:account) { create(:account) }
  let!(:org) { account.organizations.first }
  let!(:ai_model) { Assistant::AIModel.create!(model_id: "test-model", provider: "mistral", name: "Test") }
  let!(:chat) { Assistant::Chat.create!(assistant_ai_model: ai_model, account: account) }
  let(:tool) { described_class.new(chat: chat) }

  let!(:working_hours) do
    org.working_hours.setup_default_working_hours
    org.working_hours
  end

  let(:timezone) { org.timezone }
  let(:holidays) { org.schedules.on(Time.zone.now.beginning_of_day).map(&:upcoming_date) }

  around do |example|
    WorkingHourSchedule::AvailableSchedule.new(
      working_hours: working_hours,
      timezone: timezone,
      holidays: holidays
    ).eval do
      travel_to WorkingHours.advance_to_working_time(Chronic.parse("9am", now: Time.zone.now)) do
        example.run
      end
    end
  end

  describe ".description" do
    it "includes Queue and appointments" do
      expect(described_class.description).to include("Queue and appointments")
    end

    it "includes at least one capability from ChatAgent::CAPABILITIES" do
      first_capability = Calendar::ChatAgent::CAPABILITIES.first
      expect(described_class.description).to include(first_capability)
    end
  end

  describe "#available_providers" do
    context "when providers are available today" do
      let!(:provider) { create(:provider_profile) }

      it "returns a toon-formatted string" do
        result = tool.available_providers
        expect(result).to be_a(String)
        expect(result).to include("available_providers")
      end
    end

    context "when no providers are available" do
      it "returns a toon-formatted string with an empty list" do
        result = tool.available_providers
        expect(result).to be_a(String)
        expect(result).to include("available_providers")
      end
    end
  end

  describe "#find_sub_agent" do
    # find_sub_agent uses Ruby 3.1 anonymous block forwarding (&), so a block must be passed
    # when calling it directly in tests. The empty block is intentional.
    # rubocop:disable Lint/EmptyBlock

    it "creates a new Calendar::ChatAgent on first call" do
      expect { tool.find_sub_agent {} }
        .to change(Assistant::Chat, :count).by(1)
    end

    it "returns an Assistant::Chat linked to the parent chat" do
      agent = tool.find_sub_agent {}
      expect(agent).to be_a(Assistant::Chat)
      expect(agent.parent).to eq(chat)
    end

    it "returns the same record on subsequent calls (find_or_create_by! is idempotent)" do
      first_agent  = tool.find_sub_agent {}
      second_agent = tool.find_sub_agent {}
      expect(second_agent.id).to eq(first_agent.id)
    end

    it "does not create a second record on a repeat call" do
      tool.find_sub_agent {}
      expect { tool.find_sub_agent {} }
        .not_to change(Assistant::Chat, :count)
    end

    it "records the agent as previously new on first creation" do
      agent = tool.find_sub_agent {}
      expect(agent).to be_previously_new_record
    end

    # rubocop:enable Lint/EmptyBlock
  end

  describe "#append_available_providers_instructions" do
    it "calls with_instructions on the given agent with the providers toon" do
      agent = tool.find_sub_agent {} # rubocop:disable Lint/EmptyBlock
      allow(agent).to receive(:with_instructions)

      tool.append_available_providers_instructions(agent: agent)

      expect(agent).to have_received(:with_instructions).with(
        a_string_including("available_providers"),
        append: true
      )
    end
  end

  describe "#execute" do
    let(:done_response) do
      instance_double(
        RubyLLM::Message,
        content: {"status" => "done", "message" => "Session started"}.to_json
      )
    end

    # Create a real sub-agent and set it as the memoised @sub_agent so that
    # reset_sub_agent! can call status_closed! on it without errors
    let!(:sub_agent_record) do
      tool.find_sub_agent {} # rubocop:disable Lint/EmptyBlock
    end

    before do
      # Set the @sub_agent instance variable so reset_sub_agent! works correctly
      tool.instance_variable_set(:@sub_agent, sub_agent_record)
      allow(sub_agent_record).to receive(:ask).and_return(done_response)
    end

    context "when query_state is not initialise" do
      it "calls ask on the sub agent with the query" do
        tool.execute(query: "show waiting list", query_state: "instruction")
        expect(sub_agent_record).to have_received(:ask).with("show waiting list")
      end
    end

    context "when query_state is initialise" do
      it "resets the sub agent before asking" do
        allow(tool).to receive(:reset_sub_agent!)
        tool.execute(query: "start fresh", query_state: "initialise")
        expect(tool).to have_received(:reset_sub_agent!)
      end
    end

    context "when the sub agent raises a StandardError" do
      before do
        allow(sub_agent_record).to receive(:ask).and_raise(StandardError, "network failure")
      end

      it "returns a halt with the error message" do
        result  = tool.execute(query: "show waiting list", query_state: "instruction")
        payload = JSON.parse(result.content)
        expect(payload["error"]).to eq("network failure")
      end
    end
  end
end
