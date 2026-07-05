# frozen_string_literal: true

# THROWAWAY SPIKE — spec v2.2 §12, asserts 1–3 + ToolCall-id question (Q4).
# Run:      with-rvm bin/rails runner docs/re_act/spike/phase0_spike.rb
# Fallback: SPIKE_MODEL=mistral-large-latest with-rvm bin/rails runner docs/re_act/spike/phase0_spike.rb
# Creates and drops spike_* tables in the dev database. Deleted after Phase 3
# confirms its findings.

MODEL = ENV.fetch("SPIKE_MODEL", "mistral-small-latest")

ActiveRecord::Schema.define do
  create_table :spike_models, force: true do |t|
    t.string :model_id, null: false
    t.string :name, null: false
    t.string :provider, null: false
    t.jsonb :modalities, default: {}
    t.jsonb :capabilities, default: []
    t.jsonb :pricing, default: {}
    t.jsonb :metadata, default: {}
    t.timestamps
  end
  create_table :spike_chats, force: true do |t|
    t.bigint :spike_model_id
    t.timestamps
  end
  create_table :spike_messages, force: true do |t|
    t.string :role, null: false
    t.text :content
    t.json :content_raw
    t.integer :input_tokens
    t.integer :output_tokens
    t.bigint :spike_chat_id, null: false
    t.bigint :spike_model_id
    t.bigint :spike_tool_call_id
    t.timestamps
  end
  create_table :spike_tool_calls, force: true do |t|
    t.string :tool_call_id, null: false
    t.string :name, null: false
    t.jsonb :arguments, default: {}
    t.bigint :spike_message_id, null: false
    t.timestamps
  end
end

class SpikeModel < ApplicationRecord
  acts_as_model chats: :chats, chat_class: "SpikeChat", chats_foreign_key: :spike_model_id
end

class SpikeChat < ApplicationRecord
  acts_as_chat messages: :messages, message_class: "SpikeMessage",
    messages_foreign_key: :spike_chat_id,
    model: :model, model_class: "SpikeModel", model_foreign_key: :spike_model_id
end

class SpikeMessage < ApplicationRecord
  acts_as_message chat: :chat, chat_class: "SpikeChat", chat_foreign_key: :spike_chat_id,
    tool_calls: :tool_calls, tool_call_class: "SpikeToolCall",
    tool_calls_foreign_key: :spike_message_id,
    model: :model, model_class: "SpikeModel", model_foreign_key: :spike_model_id

  # Same FK-derivation workaround as Assistant::Message.
  belongs_to :parent_tool_call, class_name: "SpikeToolCall",
    foreign_key: :spike_tool_call_id, optional: true
end

class SpikeToolCall < ApplicationRecord
  acts_as_tool_call message: :message, message_class: "SpikeMessage",
    message_foreign_key: :spike_message_id, result_foreign_key: :spike_tool_call_id
end

EVENTS = []

class SpikeLookup < RubyLLM::Tool
  description "Looks up the internal code for a city. Always use this tool when asked for a city code."
  param :city, desc: "City name"

  def execute(city:)
    EVENTS << { tool_executed: city }
    halt("code for #{city} is ZX-99")
  end
end

def report(name, passed, detail = nil)
  puts format("%-60s %s %s", name, passed ? "PASS" : "FAIL", detail)
end

begin
  model = SpikeModel.create!(model_id: MODEL, name: MODEL, provider: "mistral")
  chat  = SpikeChat.create!(model: model)
  chat.with_tool(SpikeLookup)

  # Q4 probe — what does the runtime hand us at tool-call time?
  begin
    chat.on_tool_call { |tc| EVENTS << { on_tool_call: tc.id } }
  rescue NoMethodError
    EVENTS << { on_tool_call: :not_exposed_on_acts_as_chat }
  end

  # ── Assert 1: halt stops auto-continuation ────────────────────────────────
  chat.ask("What is the city code for Paris? Use your tool.")
  roles = chat.messages.order(:id).pluck(:role)
  report("1. halt stops auto-continuation",
         EVENTS.count { |e| e[:tool_executed] } == 1 && roles == %w[user assistant tool],
         roles.inspect)

  # ── Assert 2: chat.complete re-enters from the persisted transcript ──────
  chat.complete
  last = chat.messages.order(:id).last
  report("2. chat.complete re-enters", last.role == "assistant", last.role)

  # ── Assert 3: final turn = assistant message without tool calls ──────────
  report("3. final-turn detection", last.role == "assistant" && last.tool_calls.none?)

  # ── Q4: executing tool → its own ToolCall row ─────────────────────────────
  llm_ids = EVENTS.filter_map { |e| e[:on_tool_call] }
  rows    = SpikeToolCall.pluck(:tool_call_id, :id).to_h
  puts "Q4 findings:"
  puts "  on_tool_call ids seen: #{llm_ids.inspect}"
  puts "  persisted tool_call_id → row id: #{rows.inspect}"
  puts "  (row lookup: SpikeToolCall.find_by(tool_call_id: <llm id>) — unique index)"
ensure
  ActiveRecord::Migration.suppress_messages do
    %i[spike_tool_calls spike_messages spike_chats spike_models].each do |t|
      ActiveRecord::Migration.drop_table(t, if_exists: true)
    end
  end
end
