# frozen_string_literal: true

module Assistant
  module BaseAgent
    extend ActiveSupport::Concern

    class_methods do

      def create_agent!(**kwargs)
        create!(**kwargs).tap do |record|
          record.update(agent: name)
        end
      end
    end
  end
end
