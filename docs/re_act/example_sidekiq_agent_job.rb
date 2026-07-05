# frozen_string_literal: true
#
# Example host-app integration of the ReAct module (spec v2.1).
# Scenario: an "account review" orchestrator composed from two registered sub-agents —
#   1. usage_researcher  — read-only analysis (safe tools, zero elicitation budget)
#   2. account_messenger — drafts & sends a follow-up email (confirmable tool → gate + cascade)
#
# Convention (§3): one agent definition class per file in app/agents/ —
# Zeitwerk autoloads them; inheriting from ReAct::Agents::Base registers them.
# Native Sidekiq (not ActiveJob): args are positional and JSON-serializable.

# ─────────────────────────────────────────────────────────────────────────────
# app/agents/usage_researcher_agent.rb — leaf, read-only, budget 0
# ─────────────────────────────────────────────────────────────────────────────
class UsageResearcherAgent < ReAct::Agents::Base
  agent_name  "usage_researcher"
  description "Delegates account usage analysis. Provide a self-contained goal: " \
              "account id and, optionally, a date range."          # what parents see (slot 3)
  model       "claude-sonnet-4-5"

  role <<~ROLE
    You are a usage researcher — a sub-agent. Your answer returns to an
    orchestrating agent, not a human. Analyze a customer account's product
    usage over the requested period using your read-only tools. Be factual
    and concise; report numbers, trends, and notable changes. No pleasantries.
  ROLE

  elicitation <<~ELICIT
    ELICITATION POLICY
    Budget: 0 questions. Never ask. If a detail is missing (e.g. date range),
    proceed with an explicit assumption (default: last 90 days) and list every
    assumption you made in your final answer.
  ELICIT
  # (equivalently: `elicitation ReAct::Elicitation::ZERO_BUDGET` when the default text fits)

  tool Tools::AccountLookup      # confirmable? = false — DB read
  tool Tools::UsageMetrics       # confirmable? = false — DB read
  tool Tools::PlanCatalog        # confirmable? = false — static read

  policy max_steps: 8
  output_schema Schemas::UsageFindings   # {summary:, risk_level:, top_signals: []} → envelope **data (§10.3)
end

# ─────────────────────────────────────────────────────────────────────────────
# app/agents/account_messenger_agent.rb — leaf with a gated side effect
# ─────────────────────────────────────────────────────────────────────────────
class AccountMessengerAgent < ReAct::Agents::Base
  agent_name  "account_messenger"
  description "Delegates drafting and sending ONE follow-up email. Provide a " \
              "self-contained goal: recipient, findings summary, risk level."
  model       "claude-sonnet-4-5"

  role <<~ROLE
    You are an account messenger — a sub-agent. Your answer returns to an
    orchestrating agent, not a human. Draft a short, professional follow-up
    email to the account owner based on the findings provided in your goal,
    then send it with the send_email tool. Match tone to risk level: helpful
    for healthy accounts, proactive for at-risk ones. One email only.
  ROLE

  elicitation <<~ELICIT
    ELICITATION POLICY
    Budget: 0 questions. Never ask. Recipient, findings, and risk level are in
    your goal; if tone guidance is absent, assume professional-warm and state
    that assumption in your final answer.
    Do not ask permission to send — sending is separately confirmed at
    execution time by the system's gate.
  ELICIT

  tool Tools::SendEmail          # confirmable? = TRUE — outbound side effect (§9.2)

  policy max_steps: 5
end

# ─────────────────────────────────────────────────────────────────────────────
# app/agents/account_review_agent.rb — orchestrator: COMPOSES the two above
# ─────────────────────────────────────────────────────────────────────────────
class AccountReviewAgent < ReAct::Agents::Base
  agent_name  "account_review"
  description "Reviews an account's health and follows up when warranted"
  model       "claude-sonnet-4-5"

  role <<~ROLE
    You are an account review orchestrator. Given an account identifier,
    produce a health review and, when the findings warrant it, have a
    follow-up email sent to the account owner.
    Workflow: delegate analysis to usage_researcher first; read its findings
    (they arrive as structured data); decide whether outreach is warranted;
    if so, compose a fully self-contained goal for account_messenger that
    includes recipient, findings summary, and risk level. Finish with a brief
    review: findings, risk level, action taken (or why none).
  ROLE

  elicitation <<~ELICIT
    ELICITATION POLICY
    You may ask the user for input via the ask_user tool. Use it ONLY when:
    - the account identifier is missing or ambiguous (multiple matches)
    - findings put the account at severe risk AND outreach could plausibly
      harm the relationship — ask whether to proceed with outreach at all
    Never ask about: date ranges (researcher defaults them), email wording or
    tone (messenger owns it), anything already stated in the goal.
    When you ask: one question at a time; at most 4 mutually exclusive options
    with short labels; accept free-text answers.
    Budget: 1 question per run. If spent, proceed with explicit, stated
    assumptions and list them in your final review.
    Asking is planning-time; sending email is separately confirmed at
    execution time — do not ask permission for actions the system will gate.
  ELICIT

  tool      Tools::AskUser                # → awaiting_input (§9.3)
  sub_agent :usage_researcher             # registry reference — lazy (§4.5)
  sub_agent :account_messenger            # description inherited from the definition

  policy max_steps: 10,
         confirmation_mode: :confirmable_tools,   # send_email gates; reads run free (§9.2)
         confirmation_ttl:  86_400                # parked approvals deny-by-timeout after 24h (§8.4)
end

# ─────────────────────────────────────────────────────────────────────────────
# app/sidekiq/account_review_job.rb — the job owns the envelope (§8.1)
# ─────────────────────────────────────────────────────────────────────────────
class AccountReviewJob
  include Sidekiq::Job
  sidekiq_options queue: :agents, retry: 3
  # Sidekiq stores args as JSON — a RETRY replays the ORIGINAL run_at, which is
  # exactly the spec's rule (§8.1): a retry must be supersedable by newer runs.

  # Positional, JSON-serializable args (native Sidekiq — no keyword args).
  #   chat_id  : Integer — root chat
  #   run_at   : Float   — fencing token, minted at ENQUEUE time (see .start / .resume)
  #   decision : String? — "approve" | "deny" | free-text answer (resume only)
  def perform(chat_id, run_at, decision = nil)
    chat     = Chat.find(chat_id)
    envelope = ReAct.run(chat: chat, run_at: run_at, decision: decision)

    # ↓ hardcoded host handling — the module's contract ends at the envelope (§10)
    case envelope[:status]
    in :completed
      ReviewNotifier.done(chat, envelope)                 # broadcast + persist summary
    in :awaiting_confirmation
      # e.g. "account_review → account_messenger wants send_email(to: owner@acme.test)"
      ApprovalBroadcaster.request(chat, envelope)         # renders chain + Approve/Deny options
    in :awaiting_input
      QuestionBroadcaster.request(chat, envelope)         # renders question + option chips
    in :failed
      Honeybadger.notify("agent run failed", context: envelope)
    in :halted
      Rails.logger.info("run #{chat_id} halted (#{envelope[:reason]})")  # incl. :superseded — no action
    in :closed
      Rails.logger.info("run #{chat_id} is closed — resume refused")
    end
  end

  # ── Enqueue helpers — run_at is ALWAYS minted here, never inside perform ──
  def self.start(user, account_ref)
    chat = ReAct.spawn(:account_review, user: user,       # owner stamped on the root; copied to
                       goal: "Review account #{account_ref} and follow up if warranted.")  # sub-chats at spawn (v2.2)
    perform_async(chat.id, Time.current.to_f)
    chat
  end

  # decision: "approve"/"deny" (gate) or the user's answer / picked option value (ask_user)
  # Refused inside ReAct.run if the chat is closed (v2.2) — envelope {status: :closed}.
  def self.resume(chat_id, decision)
    chat = Chat.find(chat_id)
    return :closed unless chat.resumable?                 # cheap host-side pre-check; ReAct.run is authoritative
    perform_async(chat.id, Time.current.to_f, decision)   # fresh run_at fences zombies (§8.2)
  end

  def self.close(chat_id)                                 # user closed the conversation — terminal (§5.2)
    Chat.find(chat_id).root.close!
  end

  def self.signal(chat_id, intent)                        # intent: "pause" | "halt"
    root = Chat.find(chat_id).root
    Sidekiq.redis { |r| r.set("re_act:chat:#{root.id}:signal", intent) }
  end
end

# ─────────────────────────────────────────────────────────────────────────────
# The confirmable tool, for completeness (§4.7, §9.2)
# ─────────────────────────────────────────────────────────────────────────────
module Tools
  class SendEmail < ReAct::Domain::Ports::Tool
    def name         = "send_email"
    def description  = "Sends one email to an account owner. Irreversible."
    def confirmable? = true                                # ← the gate hook: a human approves each send

    # Authorization (§9.2, v2.2): may this run's OWNER ever send account email?
    # Checked before the gate, and re-checked at execution time on resume descents.
    def allowed?(context)
      context.user.can?(:send_account_email)               # Pundit-style; your call how it's backed
    end

    def schema       = { to: { type: "string", required: true },
                         subject: { type: "string", required: true },
                         body: { type: "string", required: true } }

    def call(context:, to:, subject:, body:)
      # context.chat is the executing (leaf) chat; context.user the root owner —
      # e.g. stamp the audit trail with who the agent acted on behalf of:
      AccountMailer.follow_up(to:, subject:, body:, on_behalf_of: context.user).deliver_now
      Dry::Monads::Success("sent to #{to}")
    rescue AccountMailer::DeliveryError => e
      Dry::Monads::Failure[:tool_error, "delivery failed: #{e.message}"]   # feedback — model replans (§6.3)
    end
  end
end

# ─────────────────────────────────────────────────────────────────────────────
# Composition payoff — same registered parts, different needs (§4.5):
#
#   # Ad-hoc orchestrator, no new class, no email capability wired in at all:
#   triage = ReAct.compose(
#     name: "quick_triage", model: "claude-sonnet-4-5",
#     role: "Run a fast risk check on the account in the goal and summarize.",
#     elicitation: ReAct::Elicitation::ZERO_BUDGET,
#     agents: %i[usage_researcher],
#     policy: { max_steps: 6 }
#   )
#   chat = ReAct.spawn(triage, goal: "Quick risk check on acme-corp")
#   AccountReviewJob.perform_async(chat.id, Time.current.to_f)
#
# Happy-path trace for the full orchestrator:
#   AccountReviewJob.start("acme-corp")
#     root: Thought → delegate usage_researcher["Analyze usage for acme-corp"]
#       researcher (depth 1): reads tools → structured findings envelope → root's observation
#     root: Thought (interprets feedback) → delegate account_messenger[
#             "Send follow-up to owner@acme.test. Findings: ... Risk: at_risk"]
#       messenger: drafts → calls send_email → GATE FIRES (confirmable)
#         messenger: awaiting_confirmation · root: blocked · job dies (§7.3)
#   AccountReviewJob.resume(root_chat_id, "approve")
#     descent finds children via spawning_tool_call → frozen args execute →
#     envelopes unwind → root finishes its review → :completed
#
# Deny instead? The denial lands as an observation in the messenger, which
# replans — typically finishing "email not sent (denied); draft included" —
# and the root's review reports that outcome. A deny steers; it doesn't kill.
# ─────────────────────────────────────────────────────────────────────────────
