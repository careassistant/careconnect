# frozen_string_literal: true

# LSP contract for every ReAct::Domain::Ports::Tool implementation (spec §11.1,
# §11.4) — including whole sub-agents (AgentTool, Phase 4). Expects let
# bindings: `tool` (the instance) and `tool_context` (a Ports::ToolContext).
RSpec.shared_examples "a ReAct tool port" do
  it "exposes a non-blank string name" do
    expect(tool.name).to be_a(String)
    expect(tool.name).not_to be_empty
  end

  it "exposes a non-blank string description" do
    expect(tool.description).to be_a(String)
    expect(tool.description).not_to be_empty
  end

  it "exposes a schema hash that never declares the reserved 'context' param" do
    expect(tool.schema).to be_a(Hash)
    expect(tool.schema.keys.map(&:to_s)).not_to include("context")
  end

  it "answers confirmable? with a boolean" do
    expect([true, false]).to include(tool.confirmable?)
  end

  it "answers allowed? with a boolean for a context" do
    expect([true, false]).to include(tool.allowed?(tool_context))
  end

  it "answers confirmation_message with a non-blank string, even for empty args" do
    message = tool.confirmation_message({})
    expect(message).to be_a(String)
    expect(message).not_to be_empty
  end
end

# Preflight contract for confirmable tools (Ports::Tool#preflight): read-only
# arg validation the adapter runs BEFORE parking, so a human is never asked to
# approve args already known to fail. Expects let bindings: `tool`,
# `good_preflight_args` (String-keyed, resolvable), and `bad_preflight_args`
# (String-keyed, referencing at least one nonexistent record).
RSpec.shared_examples "a preflighted confirmable tool" do
  it "returns an error message for args that resolve to nothing" do
    expect(tool.preflight(bad_preflight_args)).to be_a(String)
  end

  it "returns nil for args that resolve" do
    expect(tool.preflight(good_preflight_args)).to be_nil
  end
end
