# frozen_string_literal: true

module ReAct
  module Infrastructure
    module Persistence
      # Message rows → domain steps (spec §5.3, design §3.4). The §4.3
      # invariants run inside Trajectory construction, so this projection IS
      # the corrupt-history detector for torn fence windows (spec §8.2).
      class TrajectoryProjection
        SKIPPED_ROLES = %w[system user app summary].freeze

        class << self
          def from(chat)
            relevant = chat.messages.where(id: current_turn_start(chat)..).order(:created_at, :id)
              .includes(:tool_calls).reject { |message| skip?(message) }

            steps = relevant.flat_map.with_index do |message, index|
              map_message(message, last: index == relevant.size - 1)
            end

            Domain::Trajectory.new(goal: chat.goal, depth: chat.depth, steps:)
          end

          private

          # A reused specialist chat (AgentTool#find_or_spawn's continuation
          # path) or a multi-turn root (console_chat.rb's `ask`) carries prior
          # turns' messages forever — without this anchor, action_count/
          # finished?/failure_streak would accumulate across every turn ever
          # asked on the row instead of just this one, exhausting max_steps on
          # turn 2+ even though each turn's own reasoning fit the budget. A
          # chat with only one turn ever (the common case) is unaffected: the
          # anchor is that same lone user message, so scoping is a no-op.
          def current_turn_start(chat)
            chat.messages.by(:user).untagged.order(:created_at, :id).last&.id || 0
          end

          # Tagged confirmation/decision messages (Message::TAGGED_KINDS) must be
          # invisible here, not just unmapped by map_message's case/else — an
          # unskipped tagged row still counts toward `last:` below, which would
          # steal the FinalAnswer slot from the real last assistant message.
          def skip?(message)
            SKIPPED_ROLES.include?(message.role.to_s) || message.kind.in?(ReAct::Message::TAGGED_KINDS)
          end

          def map_message(message, last:)
            case message.role.to_s
            when "assistant" then assistant_steps(message, last:)
            when "tool" then observation_steps(message)
            else []
            end
          end

          def assistant_steps(message, last:)
            return actions_with_thought(message) if message.tool_calls.any?
            return [final_answer_for(message)] if last && final_content?(message)
            return [] if message.content.blank?

            [Domain::Steps::Thought.new(text: message.content.to_s)]
          end

          def final_content?(message) = message.content.present? || message.content_raw.present?

          def final_answer_for(message)
            return Domain::Steps::FinalAnswer.new(text: message.content.to_s) if message.content_raw.blank?

            raw  = message.content_raw
            text = raw["message"].presence || raw.to_json
            Domain::Steps::FinalAnswer.new(text: text.to_s, data: raw.except("message"))
          end

          def actions_with_thought(message)
            actions = message.tool_calls.map do |tool_call|
              Domain::Steps::Action.new(tool_name: tool_call.name, arguments: tool_call.arguments.to_h)
            end
            thought = message.content.to_s
            return actions if thought.empty?

            [Domain::Steps::Thought.new(text: thought)] + actions
          end

          # An unstamped tool row (tool_success nil) is not a real execution
          # result — it is the gate's suspension marker or a torn write. Skip
          # it so the Action stays pending (§4.3).
          def observation_steps(message)
            return [] if message.tool_success.nil?

            [Domain::Steps::Observation.new(content: message.content.to_s, success: message.tool_success)]
          end
        end
      end
    end
  end
end
