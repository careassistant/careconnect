---
name: Mistral-small tool-result loop failure mode
description: Mistral-small re-calls tools after failure results when the termination rule is abstract — use concrete, example-grounded per-procedure instructions instead
type: feedback
---

Mistral-small (`mistral-small-latest`) ignores abstract meta-rules like "AFTER ANY TOOL RESULT: stop" when the tool returns a failure string. It interprets the failure as an unresolved task and re-invokes the tool, causing 10+ iteration loops. The same failure mode applies on the SUCCESS path: if a success result contains state data that implies "work remaining" (e.g., an order still in `checking_out` status), Mistral generates a follow-up tool call (e.g., `finalize_checkout`) alongside its structured response — in the same generation pass, before any stop rule is evaluated.

**Why:** The model's reasoning treats both "Failure: ..." and "order still in checking_out" as evidence the task is incomplete, not as terminal answers to relay. Abstract "stop" rules don't override this reasoning because the tool call is generated *during* rule evaluation in a single forward pass. Concrete, grounded examples break the specific reasoning chain that causes the call.

**How to apply:**
- Remove blanket "AFTER ANY TOOL RESULT: stop" rules from HARD RULES sections — they are ignored when the model has a motive to act.
- Instead, inside each procedure's bullet list, add concrete examples for BOTH success and failure paths immediately after the tool call instruction:
  - Failure: "Example failure: tool returns 'Failure: Order ORD-2026-0001 is not in checking_out status' → your message is exactly that string. You are done. Do not call add_line_item again."
  - Success: "Example success: tool returns 'Success: Added items to order ORD-2026-0001 ...' → your message is exactly that string. You are done. The order stays in checking_out status — that is correct and expected. Do NOT call finalize_checkout. Do NOT call any other tool."
- The success example must name the specific tool NOT to call and must state that the intermediate state (e.g., `checking_out`) is correct and expected — this breaks the pipeline-continuation reasoning.
- Add a top-of-prompt statement breaking the sequential pipeline mental model: "Each of these is an independent, single-step operation. They are NOT sequential steps in a pipeline."
- For cardinality HARD RULEs ("ONE TOOL PER USER MESSAGE"), make them grounded with a concrete Commerce example naming the specific tool to avoid: "Example: user says 'add SVC-001 to ORD-2026-0002' → call add_line_item once → receive result → stop. Do not call finalize_checkout."
- Mistral-small responds much better to grounded examples than to abstract behavioral directives.
