# frozen_string_literal: true

class ApplicationTool < ApplicationBase
  RESULT_LIMIT                 = 20
  NEIGHBOR_DISTANCE_TOLERENACE = 0.20

  extend Langchain::ToolDefinition
  extend ActiveModel::Translation

  protected

  def t(...)
    self.class.human_attribute_name(...)
  end

  def l(...)
    I18n.l(...)
  end
end
