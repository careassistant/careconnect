# frozen_string_literal: true

require "rails_helper"

RSpec.describe Assistant::AI::ToolExecutor do
  describe ".run" do
    it "dispatches to a public instance method by action name" do
      klass = Class.new(described_class) do
        def ping(message:) = self.class::Result.new(ok: true, payload: "pong: #{message}")
      end
      result = klass.run(:ping, message: "hi")
      expect(result.ok?).to be true
      expect(result.payload).to eq("pong: hi")
    end

    it "wraps ActiveRecord::RecordInvalid as ok: false" do
      klass = Class.new(described_class) do
        def boom(**) = raise(ActiveRecord::RecordInvalid.new(Customer::Record.new))
      end
      result = klass.run(:boom)
      expect(result.ok?).to be false
      expect(result.error).to be_a(String)
    end

    it "wraps ActiveRecord::RecordNotFound as ok: false" do
      klass = Class.new(described_class) do
        def boom(**) = raise(ActiveRecord::RecordNotFound, "no such record")
      end
      result = klass.run(:boom)
      expect(result.ok?).to be false
    end

    it "lets non-AR exceptions bubble" do
      klass = Class.new(described_class) do
        def boom(**) = raise(ArgumentError, "bad")
      end
      expect { klass.run(:boom) }.to raise_error(ArgumentError, "bad")
    end
  end

  describe described_class::Result do
    it "ok? is true only when ok == true" do
      expect(described_class.new(ok: true).ok?).to be true
      expect(described_class.new(ok: false).ok?).to be false
      expect(described_class.new(ok: nil).ok?).to be false
    end
  end
end
