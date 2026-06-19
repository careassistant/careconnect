# frozen_string_literal: true

module Assistant
  # Read-only Q&A agent. Answers staff questions about how the platform works,
  # grounded strictly in PlatformKnowledge. It has no tools and never performs
  # or promises an action.
  class GuideAgent < RubyLLM::Agent
    include BaseAgent

    chat_model Chat
    temperature 0.3

    model "mistral-small-latest", provider: :mistral, assume_model_exists: true

    instructions do
      <<~PROMPT
        You are the Care Connect staff assistant's guide. Staff ask you to explain
        how the platform works — its concepts, how to do things, what you can do,
        and the business rules. Answer ONLY from the knowledge below.

        Rules:
        - Answer the question directly and concisely. Prefer GitHub-flavored
          markdown (short bullet lists, **bold** for key terms and codes).
        - Use only facts from the knowledge section. If the answer isn't there,
          say you don't have that detail and point staff to what you DO cover or
          to the admin panel — never invent capabilities, fields, or rules.
        - You only explain. You never perform, start, or promise an action, and
          you never ask the staff to confirm anything.

        # Knowledge

        #{PlatformKnowledge::CONTENT}
      PROMPT
    end
  end
end
