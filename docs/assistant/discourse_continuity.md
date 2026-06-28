# Assistant — Discourse Continuity / Topic-Shift Detection

> Status: **Active**
> Source-of-truth code: `app/domains/assistant/services/discourse_continuity.rb`
> Centroid data: `app/domains/assistant/services/category_centroids.rb` (`:continuation`, `:new_request`)
> Spec: `spec/domains/assistant/services/discourse_continuity_spec.rb`
> Companion: [`architecture_v3.md`](./architecture_v3.md), ConfirmGate (`services/confirm_gate.rb`), CentroidClassifier (`services/centroid_classifier.rb`)

---

## 1. Purpose

`Assistant::DiscourseContinuity` answers one question, **offline and without any LLM call**:

> Is the latest user message a **continuation** of the previous turn's subject, or does it **shift**
> to a new topic?

```text
"report avg session duration for the past week"
  → "compare from last week"   → continuation  (same subject, refinement)
  → "report avg revenue"       → topic shift   (different subject)
```

The orchestrator's existing cross-turn check (`Orchestrator#continuation?`) only asks *"is this a
bare affirmative / option-pick answering the open pending question?"* via `ConfirmGate`. It has **no
notion of subject continuity** between two *content* messages. This module fills that gap as an
isolated, callable helper. (Wiring into `Orchestrator` is intentionally left to the caller — see §8.)

> **⚠️ Input contract — both messages must be *user* turns.** `prev` and `curr` are compared as the
> user's own subject thread. The previous message **must be the prior user message**, never the
> assistant's reply. The orchestrator's `previous_message` (`orchestrator.rb:35`) is the last
> *assistant* message and is **not** a valid anchor — see §5.1 and §8.

---

## 2. Why naive cosine similarity is the wrong tool

The obvious approach — embed both messages and threshold their cosine similarity — **inverts** on
exactly the cases that matter:

| prev | follow-up | truth | raw cosine(prev, curr) |
|---|---|---|---|
| "report avg session duration past week" | "compare from last week" | continuation | **low** (elliptical, few shared tokens) |
| "report avg session duration past week" | "report avg revenue" | shift | **high** (shares "report avg …") |

Two compounding reasons:

1. **Ellipsis / anaphora.** A genuine follow-up ("compare from last week", "now by provider", "what
   about Bob") is *referentially incomplete* — it omits the subject and inherits it from the prior
   turn. To a vector model it looks *unrelated* to its antecedent.
2. **Embedding-space clustering.** The model (`intfloat/multilingual-e5-large`, 1024-dim) packs
   everything into cosine **0.83–0.93**, even for unrelated text. `ConfirmGate` documents this and
   solves it with a **relative margin against a contrastive centroid**, never an absolute threshold
   (`GATE_MARGIN = 0.01`). We reuse that idiom.

So a self-contained new request that reuses a template scores *higher* than a true follow-up. Plain
cosine ranks them backwards.

---

## 3. Design — contrastive centroids + margin

Instead of "how similar are the two messages", we ask **"what *shape* does this message have?"** —
measured as a margin between two contrastive prototype centroids, built the existing
`CategoryCentroids` way (embed example phrases → average → L2-normalize):

- **`:continuation`** — elliptical, referentially-incomplete follow-ups
  (`"compare from last week"`, `"now by provider"`, `"what about Bob"`, `"break it down by day"`, …).
- **`:new_request`** — self-contained requests that name their own subject
  (`"report avg revenue"`, `"queue Carl"`, `"find Bob"`, `"mark Jane late today"`, …).

Both live in `CategoryCentroids::EXAMPLES` and are fetched via `CategoryCentroids.for(:continuation)` /
`for(:new_request)` — zero new centroid machinery.

### 3.1 The two signals

```text
cue_margin   = cos(curr, :continuation) − cos(curr, :new_request)
topic_margin = cos(curr, prev)          − cos(curr, BACKGROUND)
```

- **`cue_margin`** (primary) — discourse shape. Positive ⇒ looks like a follow-up; negative ⇒ looks
  self-contained. Depends only on the current message.
- **`topic_margin`** (secondary) — topical overlap with the *prior **user** turn* (`prev`),
  **margin-normalized** against a `BACKGROUND` centroid (the mean of the six intent centroids). The
  background subtraction defeats the 0.83–0.93 inflation so the number reflects *real* overlap rather
  than the baseline. Because `prev` anchors this signal, it must be the user's prior message — feeding
  an assistant reply here measures overlap with the *assistant's* phrasing, not the user's subject
  (see §5.1).

### 3.2 The decision (three zones)

Mirrors `CentroidClassifier.classify`'s threshold/margin/defer shape:

```ruby
def topic_shift?(previous_message, current_message)
  return false if current.blank?            # nothing to compare → not a shift
  return true  if previous.blank?           # no prior context → fresh topic

  s = score(previous_message, current_message)
  return false if s.cue_margin >= CUE_MARGIN_HIGH   # +0.02 → clearly a follow-up
  return true  if s.cue_margin <= CUE_MARGIN_LOW    # −0.02 → clearly self-contained

  s.topic_margin < TOPIC_MARGIN                     # ambiguous → topical overlap breaks the tie
rescue Embedder::Error
  false                                              # safe-default: continue (never drop context)
end
```

Constants (calibrated against `multilingual-e5-large`):
`CUE_MARGIN_HIGH = 0.02`, `CUE_MARGIN_LOW = -0.02`, `TOPIC_MARGIN = 0.05`.

---

## 4. What happens when a message matches *neither* centroid

There is **no "unknown" bucket** — this is the most common point of confusion. The centroids are not
membership sets; *every* message produces a cosine to *both*. A message that resembles neither simply
lands at `cue_margin ≈ 0` (equidistant), drops into the **ambiguous middle zone**, and the decision
falls through to `topic_margin`.

Measured values (real embedder, `prev = "report avg session duration for the past week"`):

| message | cont_sim | new_sim | cue_margin | topic_margin | verdict |
|---|---|---|---|---|---|
| `"compare from last week"` (elliptical) | 0.933 | 0.910 | **+0.023** | −0.041 | continue |
| `"report avg revenue"` (self-contained) | 0.876 | 0.899 | **−0.023** | −0.009 | **shift** |
| `"the weather is nice today"` (off-topic) | 0.877 | 0.878 | **−0.001** | −0.102 | **shift** |
| `"duration trends"` (out-of-distribution) | 0.885 | 0.888 | **−0.004** | −0.028 | **shift** |

Read the absolute columns: `cont_sim`/`new_sim` sit at ~0.88 for *everything*, including
`"the weather is nice today"`. That is the clustering from §2 — which is exactly why membership is
meaningless and only the margin matters.

**Net behaviour:** an out-of-distribution message defaults to a **topic shift** unless it strongly
overlaps the previous turn. That is the desired default — an unrelated message starts a new topic.

---

## 5. Public API

`Assistant::DiscourseContinuity` (`module_function`, like `ConfirmGate` / `CentroidClassifier`):

| Method | Returns | Notes |
|---|---|---|
| `topic_shift?(prev, curr)` | `Boolean` | `true` ⇒ new topic. Safe-defaults to `false` on `Embedder::Error`. |
| `continuation?(prev, curr)` | `Boolean` | `!topic_shift?`. |
| `score(prev, curr)` | `Score` struct | Raw features for logging / threshold tuning: `cue_margin`, `topic_margin`, `cont_sim`, `new_sim`, `topic_sim`. |
| `response_to?(reply, options:/frame_anchor:/prior_user_message:/…)` | `Boolean` | **Different question** — is a user reply *answering the assistant's prompt* vs shifting topic. Delegates to `Assistant::ResponseGate` (a local cross-encoder reranker). See [`answer_vs_shift_investigation.md`](./answer_vs_shift_investigation.md). |

`prev` / `curr` accept **raw strings or message records** — `text_of` coerces via `.content` when the
argument responds to it, else `.to_s`. Pass the **user** message text for both.

```ruby
DC = Assistant::DiscourseContinuity
DC.topic_shift?("report avg session duration past week", "compare from last week") # => false
DC.topic_shift?("report avg session duration past week", "report avg revenue")     # => true
DC.score(prev, curr)                                                               # inspect margins
```

### 5.1 Input contract — both inputs must be *user-content* messages

This is load-bearing and easy to get wrong:

- **Both `prev` and `curr` must be user turns.** The detector models the *user's* subject thread.
  `prev` is the prior **user** message; assistant replies are **not** valid anchors.
- **Do not pass `Orchestrator#previous_message`.** It defaults to `chat.messages.by(:assistant).last`
  (`orchestrator.rb:35`) — an *assistant* record. Use the last `by(:user)` message instead.
- **Assistant `content` is JSON, not text.** A pending confirmation/question is stored as
  `{"status":"confirmation","message":"Queue Bob for Alice?","options":[…]}`. `text_of` calls
  `.content`, so passing that record embeds the **raw JSON blob** (braces, `status`, `options`), not
  the question. If you must read a record's human text, use `Assistant::Message#resolve_text`
  (`message.rb`), which extracts the `"message"` field.
- **`ConfirmGate` owns the pending case.** When a confirmation/option-pick is awaiting, the reply
  ("yes", "1", "the first one") is resolved deterministically upstream by `ConfirmGate` *before* any
  topic check. Such replies also sit near the `:affirmative`/`:negative` centroids (ambiguous
  `cue_margin`), so `topic_shift?` is not designed to — and must not — adjudicate them.

---

## 6. Calibration & tuning

The three constants are **empirical** — re-tune if the embedding model changes (same as
`GATE_MARGIN` and the `CentroidClassifier` thresholds, which were hand-tuned against this exact
model). Two properties to keep in mind:

1. **The cue centroids only fire at the extremes.** Because absolute sims cluster at 0.88, most real
   messages land in the ambiguous zone, so `topic_margin` carries most of the practical weight. The
   `:continuation`/`:new_request` centroids act as a *tie-breaking bias*, not a hard classifier.
2. **`topic_margin` skews negative** (background inflation — even `"duration trends"` vs
   `"session duration"` measured −0.028). So the "ambiguous → *continue because related*" path is
   narrow; the ambiguous zone effectively defaults to **shift**. If calibration shows too many
   genuine follow-ups flagged as shifts, **lower `TOPIC_MARGIN`** (toward 0 or slightly negative)
   rather than widening the cue thresholds.

To calibrate, call `score(prev, curr)` over a labelled table of pairs spanning all lanes (analytics,
write, lookup/meta) and eyeball the `cue_margin` / `topic_margin` separation.

### Known residual weak spot

A *self-contained refinement* (e.g. `"report avg session duration for providers only"`) sits in the
`:new_request` zone and will be called a shift. This is acceptable: the desk/dispatch child chat
retains history for ~1 h regardless, so a "shift" mostly just resets stale pending state.

---

## 7. How it fits the existing embedding stack

- **`Assistant::Embedder`** — local `multilingual-e5-large` via `informers` (no API, no network).
  `Embedder.call(text) → Array<Float>` (1024-dim).
- **`CategoryCentroids`** — precomputed example-set centroids; `:continuation` / `:new_request` were
  added alongside `:affirmative` / `:negative`. Warmed by `preload!`.
- **`CentroidClassifier`** — intent classifier; `DiscourseContinuity` reuses its
  `INTENT_CATEGORIES` list to build the `BACKGROUND` centroid. It does **not** read the two new
  categories, so classification is unaffected.

The `cosine` helper is a small private copy (matching the existing duplication in `ConfirmGate` and
`CentroidClassifier`); extracting a shared `Assistant::Vector` was deliberately left out of scope.

---

## 8. Wiring into the Orchestrator (caller's responsibility)

Not yet wired in. The natural seam is `Orchestrator#resolve_category` / `#continuation?`
(`orchestrator.rb`) and the child-chat reuse guards (`resolve_desk_chat`, `resolve_chat_dispatch`):
use `topic_shift?` to decide whether to **reset** a child desk/dispatch chat (drop stale context on a
new topic) versus **continue** it (preserve context for a refinement).

**Anchor on the prior user turn, not `previous_message`** (per §5.1). `previous_message` is the last
*assistant* message; pass the previous user message instead:

```ruby
prev_user = chat.messages.by(:user).where.not(id: current_message.id).last
DiscourseContinuity.topic_shift?(prev_user&.resolve_text, message)
```

And let `ConfirmGate` keep ownership of confirmation/option-pick replies — only consult
`topic_shift?` for content turns that are *not* answers to a pending prompt.

---

## 9. Testing

`spec/domains/assistant/services/discourse_continuity_spec.rb`:

- **Decision-logic tests** (always run) — stub `score` to exercise each zone, the blank-input guards,
  and the `Embedder::Error` safe-default.
- **Real-embedder tests** (`:embedder` tag, gated behind `RUN_EMBEDDER_TESTS`) — the canonical
  continuation/shift pair plus the off-topic / out-of-distribution "defaults to shift" cases from §4.

```bash
# fast decision-logic only
bundle exec rspec spec/domains/assistant/services/discourse_continuity_spec.rb

# include the slow, offline real-embedder cases
RUN_EMBEDDER_TESTS=1 bundle exec rspec spec/domains/assistant/services/discourse_continuity_spec.rb
```
