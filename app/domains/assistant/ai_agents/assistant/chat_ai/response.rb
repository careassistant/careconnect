# frozen_string_literal: true

module Assistant
  module ChatAI::Response
    extend ActiveSupport::Concern

    class Schema < RubyLLM::Schema
      string :status, description: "status: idle, need feedback, waiting confirmation, unfulfilled, done"
      string :message, description: "response"
      object :data, description: "Structured data returned by tools", required: false do
        string :type, description: "record type e.g. customer, provider, event, queue"
        string :toon, description: "TOON (Tabular Object-Oriented Notation) string data format"
      end
    end

    included { schema Schema }
  end
end
