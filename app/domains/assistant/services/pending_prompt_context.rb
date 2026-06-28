# frozen_string_literal: true

module Assistant
  # Assembles the runtime inputs ResponseGate / DiscourseContinuity#response_to?
  # need to decide whether a reply answers the assistant's pending prompt:
  #   - option labels (bounded prompt)        — from the assistant message
  #   - frame anchor (open-ended prompt)       — a lane-level task descriptor
  #   - prior user message (the task subject)  — the user turn before the current
  #   - catalog terms (new-item continuations) — service/product names
  #   - pronoun → entity map (anaphora)        — DialogueEntities
  #
  # Only invoked when a prompt is pending (the orchestrator gates on `awaiting?`),
  # so the catalog query / entity derivation run at most once per pending turn.
  module PendingPromptContext
    module_function

    Context = Struct.new(:options, :frame_anchor, :prior_user_message, :catalog, :entities, keyword_init: true)

    # Lane-level frame descriptors (no per-entity subject is tracked in state).
    FRAME_ANCHORS = {
      customer_ops: "managing a customer: register, update, queue, or book a customer",
      session_ops: "an order or session: add or change services and products, start or finish a session",
      attendance_ops: "provider attendance: mark a provider late, absent, or available"
    }.freeze
    DEFAULT_FRAME = "the current task"

    def build(chat:, previous_message:, category:)
      Context.new(
        options: option_labels(previous_message),
        frame_anchor: FRAME_ANCHORS.fetch(category&.to_sym, DEFAULT_FRAME),
        prior_user_message: prior_user_message(chat),
        catalog: catalog,
        entities: DialogueEntities.for(chat)
      )
    end

    def option_labels(previous_message)
      Array(previous_message&.options).filter_map { |opt| (opt["label"] || opt[:label]).presence }
    end

    # The user message *before* the current one (already appended this turn).
    def prior_user_message(chat)
      recent = chat.messages.by(:user).order(:created_at, :id).last(2)
      return "" if recent.size < 2

      recent.first.resolve_text.to_s
    end

    def catalog
      Catalog::Service.available.pluck(:name) + Catalog::Product.available.pluck(:name)
    end

    private_class_method :option_labels, :prior_user_message, :catalog
  end
end
