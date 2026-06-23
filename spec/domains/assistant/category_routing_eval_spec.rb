# frozen_string_literal: true

require "rails_helper"

# End-to-end ROUTING EVAL for CategoryClassifier.classify (the full pipeline:
# local-embedder centroid first, Mistral LLM on low confidence).
#
# This is a regression set, not a unit test — tune routing against the WHOLE set,
# never against a single trace. Its focus is the hard NEAR-DUPLICATE pairs whose
# intent shares vocabulary, which the centroid alone cannot separate:
#   - a patronage REPORT ("walk-in vs regular last week")  -> analytics
#     vs the patronage CONCEPT ("walk-in vs regular customer?") -> meta
#   - a session METRIC ("avg session duration this week")  -> analytics
#     vs a session OP ("finish session S-ABC")             -> session_ops
#   - a customer REPORT ("report customers last week")     -> analytics
#     vs a customer WRITE ("add John Smith")               -> customer_ops
#
# The centroid is local (PyTorch e5-large) so it needs the :embedder tag (heavy
# model, excluded by default — run with RUN_EMBEDDER_TESTS=1). Any message the
# centroid defers on hits Mistral, replayed from a per-message VCR cassette
# (record :once: first run records live, then cached).
RSpec.describe Assistant::CategoryClassifier, :embedder do
  cases = {
    # --- patronage: REPORT (analytics) vs CONCEPT (meta) ---
    "report customers last week, compare walkin vs regular" => :analytics,
    "walk-in vs regular customers last week" => :analytics,
    "customer patronage breakdown last month" => :analytics,
    "walk-in vs regular customer" => :meta,
    "what is a walk-in" => :meta,
    # --- sessions: METRIC (analytics) vs OP (session_ops) ---
    "chart bob's average session duration this week" => :analytics,
    "average session duration this week" => :analytics,
    "finish session S-ABC" => :session_ops,
    "start a session for John with Alice" => :session_ops,
    # --- customers: REPORT (analytics) vs WRITE (customer_ops) ---
    "report customers last week" => :analytics,
    "list new customers this week" => :analytics,
    "add John Smith" => :customer_ops,
    "update Alice's phone number" => :customer_ops,
    # --- a genuine multi-intent message must STILL resolve to :multi ---
    "add John and queue him" => :multi,
    # --- confident anchors (centroid usually wins these outright) ---
    "how's today going" => :analytics,
    "find Bob" => :lookup,
    "revenue this week" => :analytics
  }

  cases.each do |message, expected|
    it "routes #{message.inspect} to :#{expected}",
      vcr: {cassette_name: "assistant/category_routing_eval/#{message.parameterize}"} do
      expect(described_class.classify(message)).to eq(expected)
    end
  end
end
