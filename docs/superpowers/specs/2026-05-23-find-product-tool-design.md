# find_product Tool Design

## Goal

Add a `find_product` read tool to the v3 assistant pipeline so staff can look up catalog products by name, code, or SKU during a session. Pair it with a new e2e test covering the "staff doesn't know the product code → LLM resolves it → adds to order" flow.

## Architecture

`FindProduct` mirrors `FindService` exactly. It calls `Catalog::Product.hybrid_search` (available via `VectorEmbedding`), filters to available products only, and returns up to 5 matches. The tool is registered in `session_ops` and `multi` categories alongside `find_service`.

The new e2e cassette (`v3_find_product_and_add`) exercises a two-agent chain: DispatchAgent calls `find_product` to resolve a product name to `PRD-GEL`, then confirms; ActorAgent calls `add_item_to_order` after staff says yes.

## Tech Stack

Ruby on Rails, `RubyLLM::Tool`, `VectorEmbedding` concern (`hybrid_search`), `Catalog::Product` (`CodeHashids`, `status` enum), RSpec, VCR.

---

## Components

### `app/domains/assistant/services/assistant/tools/find_product.rb`

New `RubyLLM::Tool` subclass.

- `param :query, type: :string, required: true, desc: "product name fragment, code (e.g. PRD-GEL), or SKU"`
- `read? = true`, `write? = false`
- `execute(query:)`:
  1. `records = Catalog::Product.hybrid_search(query, match: "name", limit: 6)`
  2. `available = records.select(&:available?)`
  3. Return `{error: "no_matches"}` if `available.empty?`
  4. Return `{matches: available.first(5).map { |p| payload(p) }}`
- `payload(product)` returns `{code:, name:, sku:, price_cents:, currency:}` — no integer ID.

### `app/domains/assistant/services/assistant/tool_registry.rb`

Two targeted additions:
- `:find_product` added to `session_ops` list (after `:find_service`)
- `:find_product` added to `multi` list (after `:find_service`)
- `find_product: Tools::FindProduct` added to `TOOL_CLASSES`

### `spec/domains/assistant/tools/find_product_spec.rb`

Unit spec with four examples:
1. `read?` is true, `write?` is false, inherits `RubyLLM::Tool`
2. Name fragment match returns `code`, `name`, `sku`, `price_cents`, `currency`
3. Out-of-stock product is NOT returned even when name matches
4. Unrecognised query returns `{error: "no_matches"}`

### `spec/domains/assistant/orchestrator_flows_spec.rb`

New describe block: **"Find product and add to order end-to-end"**.

Setup:
- `john` — customer with an active in-session event + order (same pattern as existing `v3_add_item_to_order`)
- `alice` — provider
- `haircut` — catalog service (for starting the session)
- `gel` — `Catalog::Product` with `code: "PRD-GEL"`, `name: "Hair Gel"`, `status: :available`
- `session` — created via `SessionOrchestrator.start_from_queue!`

Stubs:
- `Commerce::Order.find_by_hashid → session[:order]` (same as existing pattern — hashid from cassette won't decode in a fresh run)

Test flow:
- Turn 1: `"add hair gel to John's order #{order.hashid}"` → expect `confirm` in reply, `pending?` true
- Turn 2: `"yes"` → expect `Commerce::OrderItem` count +1, new item references `gel` product

VCR cassette: `"features/assistant/v3_find_product_and_add"`, `match_requests_on: %i[method uri]`.

---

## Error Handling

- `no_matches` — hybrid_search returned no available products for the query.
- Out-of-stock products are silently excluded from results (the LLM should not try to add them via `add_item_to_order`).

## Testing Notes

- The e2e cassette is recorded with `RERECORD_CASSETTES=1`. It makes real LLM API calls (Mistral + DeepSeek).
- Run the unit spec first to confirm the tool works before recording the e2e cassette.
- The `Commerce::Order.find_by_hashid` stub is required because the cassette records the order hashid from the recording-time DB row, which won't exist in a replay run.
