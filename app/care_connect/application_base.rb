# frozen_string_literal: true

class ApplicationBase
  extend Dry::Initializer
  include SemanticLogger::Loggable
  include Translation

  class << self
    def call(...)
      new.call(...)
    end
  end
end
