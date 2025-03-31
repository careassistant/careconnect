# frozen_string_literal: true

class ApplicationTool < ApplicationBase
  extend Langchain::ToolDefinition
  extend ActiveModel::Translation
  RESULT_LIMIT                 = 20
  NEIGHBOR_DISTANCE_TOLERENACE = 0.20

  protected

  def t(...)
    self.class.human_attribute_name(...)
  end

  def l(...)
    I18n.l(...)
  end
end
