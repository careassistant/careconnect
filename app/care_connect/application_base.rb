# frozen_string_literal: true

class ApplicationBase
  extend Dry::Initializer
  include SemanticLogger::Loggable
  include Translation
end
