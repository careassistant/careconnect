# Investigation — "Answer vs Topic-Shift" detection (local, no-API)

> Status: **Bounded case SOLVED** (option-aware reranking, §4b); **open-ended** validated via
> frame/prior-message anchoring + mitigations (§8, §8a/§8b).
> Earlier finding (§1–§4): no local encoder model separates the cases when scored against the *bare*
> prompt. §4b shows that changed once the prompt's **options** (and, for open prompts, the prior
> user task) are used.
>
> **Implementation:** `app/domains/assistant/services/reranker.rb` (local cross-encoder wrapper) +
> `app/domains/assistant/services/response_gate.rb` (`response_to_options?` / `response_to_prompt?`).
> Specs: `spec/domains/assistant/services/{reranker,response_gate}_spec.rb` (real-model tests gated
> behind `RUN_RERANKER_TESTS`). **Not yet wired into `Orchestrator`**; model choice + 0.03 margin
> still need validation on real conversation logs.
> Related code: `app/domains/assistant/services/discourse_continuity.rb`
> Companion: [`discourse_continuity.md`](./discourse_continuity.md)
> Constraint throughout: **no external API call** — local inference only (`informers` / ONNX).

---

## 1. Goal

Given the assistant's last turn (an open question or confirmation) and the user's next message,
decide whether the message is a **response** to that prompt or a **topic shift** away from it.

Intended as a companion to `DiscourseContinuity.topic_shift?` (which handles *user→user* topic
threading). The proposed method was `response_to?(assistant_prompt, user_reply)`.

The recurring **hard cases** used as the labelled test set:

| prompt | reply | truth |
|---|---|---|
| Which provider — Alice or Bob? | `Alice` | response |
| Which provider — Alice or Bob? | `how is revenue today` | shift |
| Queue Bob for Alice? | `yes` / `no` | response |
| Queue Bob for Alice? | `actually show me the queue` | shift |
| What would you like to do next? | `queue Carl for Alice` | response |
| What would you like to do next? | `report avg revenue this week` | shift |
| What is the customer phone number? | `0917 555 1234` | response |
| What is the customer phone number? | `whats todays revenue` | shift |
| Which provider for the cut? | `make it Maria` | response |
| Anything else? | `no thanks` | response |
| Anything else? | `add a haircut to the order` | response |
| Should I queue Bob now? | `wait who is in the queue` | shift |

These deliberately include the *hardest* cases: self-contained requests answering an **open**
prompt ("queue Carl" ← "what next?"), verb-bearing value answers ("make it Maria"), and shifts that
share vocabulary with the prompt ("show me the **queue**" ← "**Queue** Bob?").

---

## 2. Why it's hard (the thesis the data confirmed)

Whether a reply is an "answer" depends on the **(question, reply) relationship and dialogue
intent**, not on the reply's content alone. A phone number and an off-topic query can be near
identical as text; only the preceding question makes one an answer and the other a shift. Encoder
models score *similarity / relevance / entailment* — none of which is the *pragmatic dialogue act*
"did this answer THIS question."

---

## 3. Experiments & results

### 3.1 Bi-encoder (e5-large) — the `response_to?` internals

`response_to?` first version: `!(standalone_request? && !adheres_to_prompt?)`, where
`standalone_request?` = `cue_margin ≤ −0.02 AND CentroidClassifier confident`, and
`adheres_to_prompt?` = `topic_margin ≥ 0.05`.

Per-reply signals (real e5 embedder):

| reply | cue_margin | classify | standalone? |
|---|---|---|---|
| `Alice` | −0.0059 | nil | false |
| `yes` | +0.0113 | nil | false |
| `queue Carl for Alice` | −0.0251 | :multi | false |
| `how is revenue today` | −0.0175 | nil | false |
| `report avg revenue this week` | −0.0205 | :analytics | **true** |
| `0917 555 1234` | −0.0161 | nil | false |

**Killer pair** — a value-answer and an off-topic query are indistinguishable:

| reply | after prompt | truth | cue_margin | classify | new_sim |
|---|---|---|---|---|---|
| `0917 555 1234` | "phone number?" | response | −0.0161 | nil | 0.8910 |
| `how is revenue today` | "which provider?" | shift | −0.0175 | nil | 0.8929 |

→ `"how is revenue today"` after "which provider?" was classified **response (wrong)**.

### 3.2 `topic_margin` is inert on a question anchor

`topic_margin(reply, prompt) = cos(reply, prompt) − cos(reply, BACKGROUND)` — **all negative**, so
`adheres_to_prompt?` at threshold 0.05 never fires:

| prompt | reply | topic_margin |
|---|---|---|
| Which provider — Alice or Bob? | `Alice` | −0.0245 |
| Which provider — Alice or Bob? | `how is revenue today` | −0.1120 |
| Queue Bob for Alice? | `yes` | −0.0702 |
| What would you like to do next? | `queue Carl for Alice` | −0.1117 |

Values *rank* correctly (Alice −0.024 > revenue −0.112) but the 0.05 threshold (tuned for
user→user overlap) is wrong for reply→question; the rescue branch is effectively dead.

### 3.3 Contrastive `new_sim − prompt_sim`

Idea: a shift looks more like a fresh request than like an answer to the prompt. Still overlaps —
`queue Carl` (resp, 0.111) sits among shifts; `actually show me the queue` (shift, 0.070) sits among
responses. No clean threshold.

### 3.4 Cross-encoder rerankers (`informers` "reranking" pipeline)

Score = `rerank.(prompt, [reply]).first[:score]` (sigmoid relevance). **None achieved a clean split**
(`resp.min > shift.max`).

| reply (truth) | ms-marco | bge-base | bge-large | mxbai-base | mxbai-large | jina-v1 | jina-v2-ml |
|---|---|---|---|---|---|---|---|
| `Alice` (resp) | 0.024 | 0.553 | 0.290 | 0.005 | 0.002 | 0.296 | 0.674 |
| `0917 555 1234` (resp) | 0.249 | 0.090 | 0.080 | 0.011 | 0.067 | 0.497 | 0.382 |
| `yes` (resp) | 0.000 | 0.000 | 0.0005 | 0.005 | 0.0007 | 0.078 | 0.033 |
| `no` (resp) | 0.000 | 0.000 | 0.0001 | 0.004 | 0.0007 | 0.093 | 0.030 |
| `queue Carl for Alice` (resp) | 0.000 | 0.0005 | 0.0001 | 0.005 | 0.004 | 0.092 | 0.049 |
| **`actually show me the queue` (shift)** | 0.007 | 0.001 | **0.053** | 0.006 | 0.001 | 0.244 | **0.158** |
| `how is revenue today` (shift) | 0.000 | 0.000 | 0.0001 | 0.003 | 0.0008 | 0.020 | 0.061 |
| `report avg revenue` (shift) | 0.000 | 0.000 | 0.0001 | 0.003 | 0.005 | 0.029 | 0.041 |
| `whats todays revenue` (shift) | 0.000 | 0.0008 | 0.0001 | 0.002 | 0.0009 | 0.060 | 0.040 |

**Failure pattern (every model):** contentless valid responses (`yes`/`no`) score ≈0; shifts that
share vocabulary with the prompt (`"show me the queue"` ↔ `"Queue Bob"`) score high. The signal is
*inverted* relative to truth.

`jina-v2-base-multilingual` was the best (alive scores, multilingual, ranks `Alice`/`0917` highest)
but still no clean split — the shift `"actually show me the queue"` (0.158) outscores genuine
responses `yes`/`no`/`queue Carl`.

### 3.5 Rerankers that could NOT be loaded

| model | reason |
|---|---|
| `BAAI/bge-reranker-v2-m3` | 404 — no ONNX export in repo |
| `mixedbread-ai/mxbai-rerank-large-v2` | Qwen2 backbone, no ONNX |
| `jinaai/jina-reranker-v3` | **Qwen3-0.6B LLM**, listwise, no ONNX |
| `jinaai/jina-reranker-m0` | Qwen2-VL backbone, no ONNX |

The newest SOTA rerankers have moved to **LLM backbones** — they can't run in `informers` (ONNX,
encoder-only), and running them *is* running an LLM.

### 3.6 jina-v2 + `ConfirmGate` hybrid

Front-gate `yes/no` via `ConfirmGate.affirmative?/negative?`, then jina-v2 score ≥ 0.20 → response.
Expanded test set → **9/13**. Failures are systematic on open prompts and verb value-answers:

| prompt | reply | truth | jina | verdict |
|---|---|---|---|---|
| What would you like to do next? | `queue Carl for Alice` | resp | 0.049 | ❌ shift |
| Which provider for the cut? | `make it Maria` | resp | 0.026 | ❌ shift |
| Anything else? | `no thanks` | resp | 0.167 | ❌ shift |
| Anything else? | `add a haircut to the order` | resp | 0.068 | ❌ shift |

Responses span 0.026–0.674, shifts 0.040–0.158 — fully overlapping; `"make it Maria"` (resp, 0.026)
< `"report avg revenue"` (shift, 0.041). No threshold separates.

### 3.7 Prior-user-message augmentation

Anchor = `"[prior user msg]. [assistant prompt]"` instead of the prompt alone (jina-v2):

| prior + prompt | reply | truth | prompt-only | prior+prompt |
|---|---|---|---|---|
| "add a shampoo to the order" + "Anything else?" | `add a haircut to the order` (resp) | resp | 0.068 | **0.413** ↑ |
| "add a shampoo to the order" + "Anything else?" | `whats todays revenue` (shift) | shift | 0.152 | **0.043** ↓ |
| "queue Bob…" + "Queue Bob for Alice?" | `actually show me the queue` (shift) | shift | 0.158 | **0.282** ↑ worse |
| "add a shampoo…" + "Anything else?" | `no thanks` (resp) | resp | 0.167 | **0.046** ↓ worse |
| "who is available" + "Alice is free. Book her?" | `yes do it` (resp) | resp | 0.049 | 0.039 |
| "who is available" + "Alice is free. Book her?" | `mark Pedro late today` (shift) | shift | 0.034 | 0.042 |

Helps when the prior turn establishes a pattern, but **worsens** lexically-overlapping shifts and
**inverts** other pairs (`"yes do it"` 0.039 < `"mark Pedro late"` 0.042). Still no separable
threshold.

### 3.8 NLI zero-shot (`Xenova/bart-large-mnli`)

Premise = `The assistant asked: "<prompt>". The user replied: "<reply>".`, labels =
`["answering the question", "changing the subject"]`.

- **Bug found:** `hypothesis_template` placeholder in `informers` is `{}` (via `.sub("{}", label)`),
  not `%s`. A `%s` template silently fails to substitute → both labels get identical scores. Fixed
  to `"The user is {}."`.
- `multi_label: true` (independent entailment): both labels ~0.99 for everything → **7/13**.
- `multi_label: false` (softmax): strong bias to "answering" (all P(ans) > 0.5); shifts interleave
  responses (`report avg revenue` shift 0.910 > `no thanks` resp 0.581) → **8/13**.

NLI also fails: a content-bearing query reads as "relevant/answering" regardless of whether it
answers *this* question.

---

## 4. Conclusion

| Paradigm | Models | Result |
|---|---|---|
| **Similarity** (bi-encoder) | e5-large cosine | no separation (inverted on value vs query) |
| **Relevance** (cross-encoder) | ms-marco, bge ×4, mxbai ×2, jina v1/v2 | no clean split (best 9-ish/13, inverted signal) |
| **Entailment** (NLI) | bart-large-mnli (both modes) | no separation (7–8/13, "answering" bias) |

Plus the `ConfirmGate` hybrid and prior-user-message augmentation — neither rescued it.

**All three local encoder paradigms fail for the same root cause:** they measure content/topical
relationship, but "did this utterance answer *this* question in *this* dialogue" is a **pragmatic
dialogue act** requiring generative, instruction-following reasoning. No off-the-shelf local encoder
model — of any paradigm — does it reliably.

---

## 4b. BREAKTHROUGH — option-aware reranking (bounded prompts)

§3.4 scored the reply against the **bare prompt** and threw away the prompt's `options`. The app's
confirmation/disambiguation prompts actually carry `Assistant::Message#options` =
`[{label:, value:}]`. Using them flips the result.

### Recipe (no API, local `informers` reranking)

```
docs   = options.each_with_index.map { |o,i| "#{i+1}. #{o.label}" } + ["a different or unrelated request"]
ranked = reranker.(user_reply, docs)          # query = reply, documents = numbered labels + sentinel
margin = ranked.first.score - sentinel.score
response? = ranked.first != sentinel && margin >= 0.03
```

Three ingredients matter:
1. **Rank reply against option labels + a sentinel** — the reranker's native job, not blob scoring.
2. **Numbered labels** (`"1. Alice"`) — digit picks (`"1"`) and ordinals (`"the first one"`) match.
3. **Margin over the sentinel** — real picks beat it (0.046–0.78); shifts tie it at ~0.000. The
   0.03 threshold sits in a wide, clean gap.

### Results (jina-v2-base-multilingual)

Initial clean set: **14/14**. Shifts pinned to the sentinel at margin 0.000; every pick (incl.
`"yeah go ahead"`→yes, `"the first one"`→numbered label) cleared the margin. Notably it fixed the
persistent `"actually show me the queue"` shift that all §3.4 framings got wrong.

Bigger messy set (24 cases: polite wrappers, ordinals, digits, Tagalog, partial names, 3-option
prompt, varied shifts):

| model | score | errors |
|---|---|---|
| jina-v2-base-multilingual | **20/24** | `yung una`, `oo`, `hindi`, `the last one` — all *resp→shift* (conservative misses) |
| Xenova/bge-reranker-large | 21/24 | `yung una`, `the last one`, **`who else is available` (shift→resp, false positive)** |

**jina-v2 preferred** despite −1: its errors are all the safe direction (a pick mislabeled as shift
→ harmless re-ask), it's purpose-built multilingual (app needs Tagalog), and base-size (faster). bge
-large's extra point hides a *false positive* (shift treated as answer) that is not gate-recoverable.

### Failure characterization & fixes
- **Cross-lingual yes/no** (`oo`, `hindi`): recover via `ConfirmGate::AFFIRMATIVE/NEGATIVE` **anchored
  regexes** (Tagalog included) as a front-gate.
- **Caveat:** front-gate with the *regexes*, NOT `ConfirmGate.affirmative?/negative?` — the latter
  fall through to a **noisy embedding gate** that false-positived `"mark Pedro late today"` → response.
- **Ordinals** (`yung una`, `the last one`): small deterministic ordinal→index map
  (first/second/third/last/una/huli → position).
- **Borderline** (`who else is available` — declining options to ask for more): genuinely fuzzy.

### Scope
Solves the **bounded** case — prompts that carry `options` (confirmations, yes/no, disambiguation).
This is a large share of real assistant prompts and exactly where §3.4 failed. **24 cases is small**
— validate the 0.03 margin + model choice on real conversation logs before shipping. Open-ended
prompts (empty `options`) are NOT covered — see §8.

---

## 5. Key technical learnings (reusable)

- **e5-large is an embedding (bi-encoder) model, not a reranker.** The `informers` "reranking"
  pipeline needs a `*ForSequenceClassification` cross-encoder (a trained relevance head over a
  `(query, doc)` *pair*). e5 is `XLMRobertaModel` (embeddings only) — it has no head to read, so it
  cannot be used for cross-encoder reranking. It can only do bi-encoder "reranking" via cosine.
- **HF 401 ≠ auth problem.** Hugging Face returns **401 for nonexistent/private repos** (security
  default). `Xenova/mDeBERTa-v3-base-mnli-xnli` 401'd because that exact ONNX repo doesn't exist.
- **`informers` zero-shot `hypothesis_template` placeholder is `{}`** (`.sub("{}", label)`), default
  `"This example is {}."`. A Ruby `%s` silently no-ops → identical per-label scores.
- **Newest SOTA rerankers are LLM-backbone** (jina-v3 = Qwen3-0.6B listwise; mxbai-large-v2 = Qwen2;
  jina-m0 = Qwen2-VL) with **no ONNX** → unrunnable in `informers`. "Try a better reranker"
  converges to "use an LLM."
- **e5 quirk:** trained with `query:` / `passage:` prefixes for asymmetric Q-A; `Embedder.call`
  feeds raw text (no prefixes), so e5's Q-A capability is underused (a partial, not full, fix).
- **e5 anisotropy:** cosines cluster at 0.83–0.93 even for unrelated text → absolute thresholds are
  unreliable; use relative margins (the `ConfirmGate`/`DiscourseContinuity` idiom).

---

## 8. Open-ended prompts (exploration — in progress)

Open-ended prompts ("What would you like to do next?", "Anything else?") carry **no options**, so
§4b's option-ranking doesn't apply. But there's a deeper issue: **for an open invitation, "answer vs
topic-shift" is largely ill-posed** — the prompt accepts *any* next action, so almost any in-scope
request *is* a valid response.

### Proposed test data (labels under review)

| prompt | reply | proposed label | note |
|---|---|---|---|
| What would you like to do next? | `queue Carl for Alice` | response | concrete next action |
| What would you like to do next? | `report today's revenue` | response | analytics is a valid next action |
| Anything else for this order? | `add a haircut` | response | action |
| Anything else? | `no thanks` / `that's all` | response | decline / close |
| How can I help? | `who's waiting in the queue` | response | a lookup |
| Done — what next? | `start Bob's session` | response | action |
| Anything else? | `wait, what did I just add?` | response | refers back, still in-flow |
| What would you like to do next? | `what's the weather today` | **out-of-scope** | off-domain |
| What would you like to do next? | `tell me a joke` | **out-of-scope** | off-domain |

### Reframe that worked: anchor on the prior user message
An open prompt lacks subject content, but the **prior user message carries the task**. So "shift" =
*switching away from the task the user was just doing*. Anchor the reranker on the prior user turn.

**Same mechanism as §4b** — rank the reply against `[context docs] + sentinel`:
- bounded prompt → context docs = numbered option labels;
- open prompt → context docs = the prior user message (the task);
- sentinel = `"a different or unrelated task/request"`; shift ⇔ sentinel wins OR margin < 0.03.

### Results (jina-v2, 12 open-ended cases)

| formulation | score |
|---|---|
| A — `score(prior+prompt, reply)` ≥ 0.15 | 8/12 |
| **B — rank reply vs `[prior_user_msg, sentinel]`, margin ≥ 0.03** | **10/12** |

B profile:
- **Shift detection 6/6** — every task-switch pinned to the sentinel at **margin 0.000** (high
  precision on "shift").
- **Continuation 4/6** — misses are **anaphora / new-sub-item**: `"queue her for Alice"` (her=Maria,
  not lexically in "register Maria"), `"add a shampoo"` (new service vs "haircut"). Same
  lexical-relevance limit; error is the safe direction (continuation→shift → re-classify).

### Takeaway
Open-ended is **not** hopeless after all — anchoring on the prior user task gives clean
**shift detection** and decent continuation detection, via the *same* rank-vs-context+sentinel
mechanism as bounded prompts. Residual weakness is anaphora/new-item continuations (lexical limit).
Still: small set (12), single model — validate before trusting the 0.03 margin.

### 8a. Residual weakness — anaphora / new-item continuations (detailed)

Two *different* mechanisms, both mislabeled shift:
- **Anaphora / ellipsis** — the reply's subject is a pronoun (`"queue her for Alice"`, her=Maria).
  No entity content in the reply to match the context.
- **New-item** — the reply adds a new item to a heterogeneous container (`"add a shampoo"` to an
  order opened with `"queue Bob for a haircut"`). Haircut ≠ shampoo lexically; the "task" is a
  *frame*, not a topic.

Root cause: cross-encoders score **relevance**; continuation is governed by **coreference** + **frame
structure** + pragmatics — none of which is relevance. So it systematically misses continuations that
don't lexically echo the prior turn.

**Diagnostic — the fix must change what the model *compares* (reply side), not the context:**

| reply | context doc | margin | verdict |
|---|---|---|---|
| `queue her for Alice` | `register customer Maria` | 0.016 | shift ✗ |
| `queue Maria for Alice` (pronoun resolved) | `register customer Maria` | **0.240** | resp ✓ |
| `queue her for Alice` | `…; active customer: Maria` (enrich ctx) | 0.009 | shift ✗ |
| `add a shampoo` | `queue Bob for a haircut` | 0.006 | shift ✗ |
| `add a shampoo` | `…; open order items: haircut` | 0.008 | shift ✗ |
| `add a shampoo` | `Bob order: add services and products` (frame anchor) | **0.030** | resp ✓ |

**Mitigations (no LLM; use dialogue state the orchestrator already has):**
1. **Resolve pronouns in the reply** from last-mentioned entities (customer/provider/order in
   `ai_session`/dispatch state): `her→Maria`. Fixes anaphora (0.016→0.240).
2. **Abstract frame-type anchor** instead of the literal prior turn: open order →
   `"<customer> order: add services and products"`; session → `"<provider> session: …"`. Fixes
   new-item (0.006→0.030).
3. **Ellipsis = continuation cue** — a dangling pronoun/no standalone subject (`"finish it"`,
   `"the same"`) is referentially dependent ⇒ bias to continuation (cheap regex, no coref needed).
4. **Catalog validation** — care_connect tasks are concrete frames; "is `shampoo` a real
   service/product?" → yes → continuation, sidestepping the reranker for new-items.

**Caveats:** anaphora is *doubly* bad — mislabeling `"queue her"` as shift drops the context needed
to resolve "her" downstream, so pronoun resolution belongs **upstream** (benefits the whole
orchestrator). Implicit/bridging refs ("the usual", ambiguous "her") still need an LLM.

### 8b. Spike — mitigations validated (16-case fresh set, jina-v2)

Pipeline tested:
```
1. Catalog pre-gate   — reply contains a known service/product?        → continuation (deterministic)
2. Pronoun resolution — substitute her/him/it/them from dialogue state → "queue Maria for Alice"
3. Rank resolved reply vs [frame_anchor, prior_user_msg, sentinel], margin ≥ 0.03 → continuation else shift
```

| variant | score |
|---|---|
| baseline (literal prior anchor only) | 12/16 |
| + catalog gate + pronoun resolve + frame anchor | 15/16 |
| **+ dual anchor `[frame_anchor, prior_user_msg]`** | **16/16** |

- Catalog pre-gate did most of the new-item work (`shampoo`/`facial`/`hair color` → instant
  continuation, no reranker).
- Pronoun resolution fixed the pure-anaphora case (`"queue her for Alice"`, no catalog word).
- **Dual anchor** fixed the one regression: `"queue Carl too"` (a parallel action) matches the
  *literal* prior doc; new-items match the *frame* doc. Best of both.
- All 7 shifts stayed correct throughout (clean separation preserved).

**Honest caveats:** 16 hand-authored cases, single model, and the frame anchors / entity maps were
written alongside the cases (some self-confirmation risk). Real validation needs (a) the dialogue
state supplied by the runtime orchestrator (`ai_session` entities, dispatch frame, `find_service`
catalog), and (b) a held-out set authored independently. But the *structure* is sound: shifts pin to
the sentinel, and the misses were all recovered by deterministic/state-based signals — not by
tuning the reranker.

### Required runtime inputs (all already in the system)
- **Catalog** — `find_service` / service+product lists for the pre-gate.
- **Active frame + entities** — from `ai_session` / the DispatchAgent state, to build the frame
  anchor and the pronoun map.
- **Prior user message** — `chat.messages.by(:user)…` for the literal anchor.

---

## 6. Open decision (no-API)

Encoder avenue exhausted. Remaining options:

1. **Local LLM via `llama.cpp`** (in-process, no external API) — a small instruct model
   (e.g. Qwen2.5-1.5B-Instruct, Llama-3.2-1B) prompted "is this reply answering the question or
   changing the subject?". The only local class that can do the dialogue-act judgment. Repo has
   `docs/llamacpp.md` infra. Needs a model + wiring spike.
2. **Ship conservative bi-encoder** — `response_to? = !standalone_request?` + `ConfirmGate` for
   yes/no. Catches clear shifts only; document limits. No new model.
3. **Drop `response_to?`** — keep `DiscourseContinuity` as the user→user `topic_shift?` detector only.

**Caveat:** the 13-case set is a deliberate stress test (heavy on open prompts / ambiguous answers).
If real prompts are mostly bounded confirmations + specific slot questions, a conservative detector
may be "good enough" in practice. Worth measuring on real conversation logs before committing to a
local-LLM build.
