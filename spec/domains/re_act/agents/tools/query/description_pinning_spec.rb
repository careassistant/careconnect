# frozen_string_literal: true

require "rails_helper"

# Characterization guard for the model-class refactor
# (docs/superpowers/specs/2026-07-11-query-model-classes-design.md): the
# generated description is embedded in every body-matched leaf cassette, so
# a full-column (default) instance must render it byte-identically to the
# fixtures captured before the refactor. If a description change is ever
# INTENDED, regenerate the fixtures (see the rails runner one-liner in the
# plan) and re-record the affected leaf cassettes in the same commit.
RSpec.describe "ReAct::Tools::Query description pinning" do
  ReAct::Tools::Query::Registry.model_keys.each do |key|
    it "renders the #{key} description byte-identically to its pinned fixture" do
      fixture = Rails.root.join("spec/fixtures/re_act/query_descriptions/#{key}.txt").read
      expect(ReAct::Tools::Query.new(models: [key]).description).to eq(fixture)
    end
  end
end
