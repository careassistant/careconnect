# frozen_string_literal: true

module AI
  module Tools
    class BaseTool < ApplicationBase
      extend ActiveModel::Translation

      protected

      def t(...)
        self.class.human_attribute_name(...)
      end

      def l(...)
        I18n.l(...)
      end
    end
  end
end
