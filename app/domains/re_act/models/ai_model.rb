# frozen_string_literal: true

module ReAct
  # ReAct's own model object over the shared assistant_ai_models table
  # (ReAct v2 Phase 3 design §1 decision 1).
  class AIModel < ApplicationRecord
    self.table_name = "assistant_ai_models"

    acts_as_model chats: :chats,
      chat_class: "ReAct::Chat",
      chats_foreign_key: :assistant_ai_model_id
  end
end
