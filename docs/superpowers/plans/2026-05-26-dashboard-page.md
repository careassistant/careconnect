# Dashboard Page Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build the `/dashboards` page with sessions + revenue summary stat cards and a paginated, period-filtered recent invoices table.

**Architecture:** Backend adds period+cursor pagination to `Api::InvoicesController#index`. Frontend uses three React Query hooks (`useSessionsSummary`, `useInvoicesSummary`, `useRecentInvoices`) feeding three isolated stat/table components inside a `DashboardPage`. Loading state uses `animate-spin-border-success-shimmering` (new CSS class) on each card container; error state uses the existing `animate-spin-border-red-shimmering`.

**Tech Stack:** Rails 7, React, @tanstack/react-query (useQuery + useInfiniteQuery), Tailwind CSS, Jest + React Testing Library

---

## File Map

| Action | Path | Responsibility |
|--------|------|----------------|
| Modify | `app/controllers/api/invoices_controller.rb` | Add period + cursor pagination to index |
| Modify | `app/frontend/styles/tailwind.css` | Add `animate-spin-border-success-shimmering` |
| Create | `app/frontend/features/Dashboard/useDashboard.js` | Three React Query hooks |
| Create | `app/frontend/features/Dashboard/DeltaBadge.jsx` | ↑/↓/– delta display |
| Create | `app/frontend/features/Dashboard/SessionsStatCard.jsx` | Sessions summary card |
| Create | `app/frontend/features/Dashboard/RevenueStatCard.jsx` | Revenue summary card |
| Create | `app/frontend/features/Dashboard/RecentInvoicesTable.jsx` | Paginated invoices table |
| Create | `app/frontend/pages/DashboardPage.jsx` | Page shell, wires all cards |
| Modify | `app/frontend/App.tsx` | Replace stub with `<DashboardPage />` |
| Create | `app/frontend/features/Dashboard/__tests__/DeltaBadge.test.jsx` | |
| Create | `app/frontend/features/Dashboard/__tests__/SessionsStatCard.test.jsx` | |
| Create | `app/frontend/features/Dashboard/__tests__/RevenueStatCard.test.jsx` | |
| Create | `app/frontend/features/Dashboard/__tests__/RecentInvoicesTable.test.jsx` | |

---

## Task 1: Backend — update InvoicesController#index with period + cursor pagination

**Files:**
- Modify: `app/controllers/api/invoices_controller.rb`
- Modify: `spec/requests/api/invoices_spec.rb`

- [ ] **Step 1: Write the failing request specs**

Add this `describe` block inside the existing `RSpec.describe "Api::InvoicesController"` in `spec/requests/api/invoices_spec.rb`, after all existing blocks:

```ruby
describe "GET /api/invoices" do
  let(:customer) { create(:customer_record) }

  def paid_invoice(created_at:)
    order = create(:commerce_order, :checking_out, :with_service_item, customer: customer)
    post "/api/invoices", params: {
      order_ids: [order.hashid],
      payment: { method: "cash", tendered_cents: order.reload.total_cents + 100 }
    }
    Commerce::Invoice.last.tap { |i| i.update_column(:created_at, created_at) }
  end

  it "returns paid inbound invoices within the default period (week), newest first" do
    paid_invoice(created_at: 3.days.ago)
    paid_invoice(created_at: 10.days.ago) # outside week window

    get "/api/invoices"

    expect(response).to have_http_status(:ok)
    body = response.parsed_body
    expect(body.size).to eq(1)
    expect(body.first).to include("receipt_number", "total", "created_at")
  end

  it "respects the period param" do
    paid_invoice(created_at: 8.days.ago)

    get "/api/invoices", params: { period: "two_weeks" }

    expect(response.parsed_body.size).to eq(1)
  end

  it "paginates with the before cursor" do
    inv1 = paid_invoice(created_at: 1.day.ago)
    inv2 = paid_invoice(created_at: 2.days.ago)

    get "/api/invoices", params: { period: "week", per_page: "1" }
    first_page = response.parsed_body
    expect(first_page.size).to eq(1)
    expect(first_page.first["receipt_number"]).to eq(inv1.receipt_number)

    get "/api/invoices", params: {
      period: "week", per_page: "1", before: first_page.first["created_at"]
    }
    second_page = response.parsed_body
    expect(second_page.first["receipt_number"]).to eq(inv2.receipt_number)
  end
end
```

- [ ] **Step 2: Run to verify they fail**

```bash
with-rvm bin/rspec spec/requests/api/invoices_spec.rb -e "GET /api/invoices" 2>&1 | tail -10
```

Expected: fails (current index action calls undefined `paid_invoices` method or returns wrong scope).

- [ ] **Step 3: Rewrite the index action**

In `app/controllers/api/invoices_controller.rb`, replace the `index` action:

```ruby
def index
  since = case params[:period]
          when "two_weeks" then 14.days.ago
          when "month"     then 30.days.ago
          when "quarter"   then 90.days.ago
          else                  7.days.ago
          end

  per_page = params[:per_page].to_i.clamp(1, 50)
  per_page = 10 if per_page.zero?

  scope = Commerce::Invoice.inbound.paid
    .where(created_at: since..Time.current)
    .order(created_at: :desc)
    .limit(per_page)

  scope = scope.where(created_at: ...Time.parse(params[:before])) if params[:before].present?

  render json: scope.map { |i| i.to_string_hash_chat.merge("created_at" => i.created_at.iso8601) }
end
```

- [ ] **Step 4: Run the new specs**

```bash
with-rvm bin/rspec spec/requests/api/invoices_spec.rb -e "GET /api/invoices"
```

Expected: all 3 pass.

- [ ] **Step 5: Run rubocop**

```bash
with-rvm bundle exec rubocop app/controllers/api/invoices_controller.rb
```

Fix any offenses.

- [ ] **Step 6: Commit**

```bash
git add app/controllers/api/invoices_controller.rb spec/requests/api/invoices_spec.rb
git commit -m "feat: add period + cursor pagination to GET /api/invoices"
```

---

## Task 2: Add animate-spin-border-success-shimmering CSS class

**Files:**
- Modify: `app/frontend/styles/tailwind.css`

- [ ] **Step 1: Add the new class**

In `app/frontend/styles/tailwind.css`, add the following immediately after the `.dark .animate-spin-border-red-shimmering` block (around line 153):

```css
.animate-spin-border-success-shimmering {
  border: 1px solid transparent;
  background:
    linear-gradient(var(--cc-input-bg), var(--cc-input-bg)) padding-box,
    conic-gradient(
      from var(--border-angle),
      rgb(228 228 231) 0%,
      rgb(228 228 231) 70%,
      var(--cc-accent) 85%,
      rgb(110 231 183) 92%,
      rgb(228 228 231) 100%
    ) border-box;
  animation: spin-border 3s linear infinite;
}

.dark .animate-spin-border-success-shimmering {
  background:
    linear-gradient(var(--cc-input-bg), var(--cc-input-bg)) padding-box,
    conic-gradient(
      from var(--border-angle),
      rgb(63 63 70) 0%,
      rgb(63 63 70) 70%,
      var(--cc-accent) 85%,
      rgb(110 231 183) 92%,
      rgb(63 63 70) 100%
    ) border-box;
}
```

- [ ] **Step 2: Commit**

```bash
git add app/frontend/styles/tailwind.css
git commit -m "feat: add animate-spin-border-success-shimmering CSS class"
```

---

## Task 3: useDashboard.js + DeltaBadge (TDD)

**Files:**
- Create: `app/frontend/features/Dashboard/useDashboard.js`
- Create: `app/frontend/features/Dashboard/DeltaBadge.jsx`
- Create: `app/frontend/features/Dashboard/__tests__/DeltaBadge.test.jsx`

- [ ] **Step 1: Write DeltaBadge test**

Create `app/frontend/features/Dashboard/__tests__/DeltaBadge.test.jsx`:

```jsx
import { render, screen } from "@testing-library/react";
import { DeltaBadge } from "../DeltaBadge";

describe("DeltaBadge", () => {
  it("renders ↑ in green for positive values", () => {
    render(<DeltaBadge value={25.0} />);
    const el = screen.getByText("↑ 25%");
    expect(el).toHaveClass("text-green-600");
  });

  it("renders ↓ in red for negative values", () => {
    render(<DeltaBadge value={-10.5} />);
    const el = screen.getByText("↓ 10.5%");
    expect(el).toHaveClass("text-red-600");
  });

  it("renders – in grey for null", () => {
    render(<DeltaBadge value={null} />);
    const el = screen.getByText("–");
    expect(el).toHaveClass("text-zinc-400");
  });

  it("renders – 0% in grey for zero", () => {
    render(<DeltaBadge value={0} />);
    const el = screen.getByText("– 0%");
    expect(el).toHaveClass("text-zinc-400");
  });
});
```

- [ ] **Step 2: Run to verify it fails**

```bash
cd /Users/qen/Projects/recursiveloop/care_connect && npx jest DeltaBadge.test 2>&1 | tail -10
```

Expected: fails with `Cannot find module '../DeltaBadge'`.

- [ ] **Step 3: Create DeltaBadge.jsx**

Create `app/frontend/features/Dashboard/DeltaBadge.jsx`:

```jsx
export function DeltaBadge({ value }) {
  if (value == null) return <span className="text-zinc-400">–</span>;
  if (value > 0) return <span className="text-green-600 dark:text-green-400">↑ {value}%</span>;
  if (value < 0) return <span className="text-red-600 dark:text-red-400">↓ {Math.abs(value)}%</span>;
  return <span className="text-zinc-400">– 0%</span>;
}
```

- [ ] **Step 4: Create useDashboard.js**

Create `app/frontend/features/Dashboard/useDashboard.js`:

```js
import { useQuery, useInfiniteQuery } from "@tanstack/react-query";

function csrfToken() {
  return document.querySelector('meta[name="csrf-token"]')?.content;
}

async function apiFetch(url) {
  const res = await fetch(url, {
    headers: { Accept: "application/json", "X-CSRF-Token": csrfToken() },
    credentials: "same-origin",
  });
  if (!res.ok) throw new Error(`${res.status}`);
  return res.json();
}

export function useSessionsSummary() {
  return useQuery({
    queryKey: ["dashboard", "sessions-summary"],
    queryFn: () => apiFetch("/api/sessions/summary"),
  });
}

export function useInvoicesSummary() {
  return useQuery({
    queryKey: ["dashboard", "invoices-summary"],
    queryFn: () => apiFetch("/api/invoices/summary"),
  });
}

export function useRecentInvoices(period) {
  return useInfiniteQuery({
    queryKey: ["dashboard", "invoices", period],
    queryFn: ({ pageParam }) => {
      const params = new URLSearchParams({ period, per_page: "10" });
      if (pageParam) params.set("before", pageParam);
      return apiFetch(`/api/invoices?${params}`);
    },
    initialPageParam: null,
    getNextPageParam: (lastPage) => {
      if (lastPage.length < 10) return undefined;
      return lastPage[lastPage.length - 1].created_at;
    },
  });
}
```

- [ ] **Step 5: Run DeltaBadge tests**

```bash
cd /Users/qen/Projects/recursiveloop/care_connect && npx jest DeltaBadge.test 2>&1 | tail -10
```

Expected: 4 passing.

- [ ] **Step 6: Commit**

```bash
git add app/frontend/features/Dashboard/
git commit -m "feat: add useDashboard hooks and DeltaBadge component"
```

---

## Task 4: SessionsStatCard (TDD)

**Files:**
- Create: `app/frontend/features/Dashboard/__tests__/SessionsStatCard.test.jsx`
- Create: `app/frontend/features/Dashboard/SessionsStatCard.jsx`

- [ ] **Step 1: Write the failing test**

Create `app/frontend/features/Dashboard/__tests__/SessionsStatCard.test.jsx`:

```jsx
import { render, screen, waitFor, fireEvent } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { SessionsStatCard } from "../SessionsStatCard";

function makeWrapper() {
  const qc = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return ({ children }) => (
    <QueryClientProvider client={qc}>{children}</QueryClientProvider>
  );
}

const SUMMARY = {
  today_occurred: 12,
  today_cancelled: 3,
  cancellation_ratio: 20.0,
  avg_duration_seconds: 2700,
  trailing_7day_avg_occurred: 10.0,
  trailing_7day_occurred_delta_pct: 20.0,
  same_weekday_4week_avg_occurred: 11.0,
  same_weekday_4week_occurred_delta_pct: null,
};

beforeEach(() => {
  global.fetch = jest.fn();
  document.head.innerHTML = '<meta name="csrf-token" content="tok">';
});

describe("SessionsStatCard", () => {
  it("renders occurred, cancelled, ratio, avg duration after load", async () => {
    global.fetch.mockResolvedValueOnce({ ok: true, json: async () => SUMMARY });
    render(<SessionsStatCard />, { wrapper: makeWrapper() });

    await waitFor(() => expect(screen.getByText("12")).toBeInTheDocument());
    expect(screen.getByText("3")).toBeInTheDocument();
    expect(screen.getByText(/20%\s*ratio/)).toBeInTheDocument();
    expect(screen.getByText("45m")).toBeInTheDocument();
  });

  it("shows positive delta as ↑ in green", async () => {
    global.fetch.mockResolvedValueOnce({ ok: true, json: async () => SUMMARY });
    render(<SessionsStatCard />, { wrapper: makeWrapper() });

    await waitFor(() => screen.getByText("↑ 20%"));
    expect(screen.getByText("↑ 20%")).toHaveClass("text-green-600");
  });

  it("shows – for null delta", async () => {
    global.fetch.mockResolvedValueOnce({ ok: true, json: async () => SUMMARY });
    render(<SessionsStatCard />, { wrapper: makeWrapper() });

    await waitFor(() => screen.getByText("12"));
    expect(screen.getByText("–")).toBeInTheDocument();
  });

  it("applies animate-spin-border-success-shimmering while loading", () => {
    global.fetch.mockReturnValue(new Promise(() => {}));
    const { container } = render(<SessionsStatCard />, { wrapper: makeWrapper() });
    expect(container.firstChild).toHaveClass("animate-spin-border-success-shimmering");
  });

  it("applies animate-spin-border-red-shimmering and shows retry on error", async () => {
    global.fetch.mockResolvedValueOnce({ ok: false, status: 500, json: async () => ({}) });
    const { container } = render(<SessionsStatCard />, { wrapper: makeWrapper() });

    await waitFor(() => screen.getByText(/Failed to load sessions/));
    expect(container.firstChild).toHaveClass("animate-spin-border-red-shimmering");
    expect(screen.getByRole("button", { name: /retry/i })).toBeInTheDocument();
  });
});
```

- [ ] **Step 2: Run to verify failure**

```bash
cd /Users/qen/Projects/recursiveloop/care_connect && npx jest SessionsStatCard.test 2>&1 | tail -10
```

Expected: fails with `Cannot find module '../SessionsStatCard'`.

- [ ] **Step 3: Create SessionsStatCard.jsx**

Create `app/frontend/features/Dashboard/SessionsStatCard.jsx`:

```jsx
import { useSessionsSummary } from "./useDashboard";
import { DeltaBadge } from "./DeltaBadge";

function formatDuration(seconds) {
  if (seconds == null) return "–";
  const h = Math.floor(seconds / 3600);
  const m = Math.floor((seconds % 3600) / 60);
  return h > 0 ? `${h}h ${m}m` : `${m}m`;
}

export function SessionsStatCard() {
  const { data, isLoading, isError, refetch } = useSessionsSummary();

  const borderClass = isLoading
    ? "animate-spin-border-success-shimmering"
    : isError
    ? "animate-spin-border-red-shimmering"
    : "cc-input-pill";

  return (
    <div className={`rounded-2xl px-4 py-4 ${borderClass}`}>
      <h3 className="text-sm font-semibold mb-3" style={{ color: "var(--cc-text)" }}>
        Sessions Today
      </h3>
      {isError ? (
        <div className="text-sm" style={{ color: "var(--cc-danger)" }}>
          Failed to load sessions{" "}
          <button onClick={() => refetch()} className="underline">Retry</button>
        </div>
      ) : (
        <dl className="space-y-1 text-sm">
          <div className="flex items-center gap-2">
            <dt className="text-zinc-500 w-28">Occurred</dt>
            <dd className="font-medium">{isLoading ? "—" : data.today_occurred}</dd>
          </div>
          <div className="flex items-center gap-2">
            <dt className="text-zinc-500 w-28">Cancelled</dt>
            <dd className="font-medium">{isLoading ? "—" : data.today_cancelled}</dd>
            {!isLoading && data.cancellation_ratio != null && (
              <dd className="text-zinc-400">{data.cancellation_ratio}% ratio</dd>
            )}
          </div>
          <div className="flex items-center gap-2">
            <dt className="text-zinc-500 w-28">Avg duration</dt>
            <dd className="font-medium">
              {isLoading ? "—" : formatDuration(data.avg_duration_seconds)}
            </dd>
          </div>
          <div className="flex items-center gap-2">
            <dt className="text-zinc-500 w-28">7-day avg</dt>
            <dd className="font-medium">
              {isLoading ? "—" : data.trailing_7day_avg_occurred}
            </dd>
            {!isLoading && <DeltaBadge value={data.trailing_7day_occurred_delta_pct} />}
          </div>
          <div className="flex items-center gap-2">
            <dt className="text-zinc-500 w-28">Weekday avg</dt>
            <dd className="font-medium">
              {isLoading ? "—" : data.same_weekday_4week_avg_occurred}
            </dd>
            {!isLoading && <DeltaBadge value={data.same_weekday_4week_occurred_delta_pct} />}
          </div>
        </dl>
      )}
    </div>
  );
}
```

- [ ] **Step 4: Run tests**

```bash
cd /Users/qen/Projects/recursiveloop/care_connect && npx jest SessionsStatCard.test 2>&1 | tail -15
```

Expected: all 5 pass.

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Dashboard/SessionsStatCard.jsx app/frontend/features/Dashboard/__tests__/SessionsStatCard.test.jsx
git commit -m "feat: add SessionsStatCard"
```

---

## Task 5: RevenueStatCard (TDD)

**Files:**
- Create: `app/frontend/features/Dashboard/__tests__/RevenueStatCard.test.jsx`
- Create: `app/frontend/features/Dashboard/RevenueStatCard.jsx`

- [ ] **Step 1: Write the failing test**

Create `app/frontend/features/Dashboard/__tests__/RevenueStatCard.test.jsx`:

```jsx
import { render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { RevenueStatCard } from "../RevenueStatCard";

function makeWrapper() {
  const qc = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return ({ children }) => (
    <QueryClientProvider client={qc}>{children}</QueryClientProvider>
  );
}

const SUMMARY = {
  today_revenue: { cents: 150000, currency_iso: "PHP" },
  trailing_7day_avg: { cents: 120000, currency_iso: "PHP" },
  trailing_7day_delta_pct: 25.0,
  same_weekday_4week_avg: { cents: 135000, currency_iso: "PHP" },
  same_weekday_4week_delta_pct: null,
};

beforeEach(() => {
  global.fetch = jest.fn();
  document.head.innerHTML = '<meta name="csrf-token" content="tok">';
});

describe("RevenueStatCard", () => {
  it("renders formatted money values after load", async () => {
    global.fetch.mockResolvedValueOnce({ ok: true, json: async () => SUMMARY });
    render(<RevenueStatCard />, { wrapper: makeWrapper() });

    await waitFor(() => expect(screen.getByText("₱1,500.00")).toBeInTheDocument());
    expect(screen.getByText("₱1,200.00")).toBeInTheDocument();
    expect(screen.getByText("₱1,350.00")).toBeInTheDocument();
  });

  it("shows ↑ delta for positive and – for null", async () => {
    global.fetch.mockResolvedValueOnce({ ok: true, json: async () => SUMMARY });
    render(<RevenueStatCard />, { wrapper: makeWrapper() });

    await waitFor(() => screen.getByText("↑ 25%"));
    expect(screen.getByText("–")).toBeInTheDocument();
  });

  it("applies animate-spin-border-success-shimmering while loading", () => {
    global.fetch.mockReturnValue(new Promise(() => {}));
    const { container } = render(<RevenueStatCard />, { wrapper: makeWrapper() });
    expect(container.firstChild).toHaveClass("animate-spin-border-success-shimmering");
  });

  it("applies animate-spin-border-red-shimmering on error", async () => {
    global.fetch.mockResolvedValueOnce({ ok: false, status: 500, json: async () => ({}) });
    const { container } = render(<RevenueStatCard />, { wrapper: makeWrapper() });

    await waitFor(() => screen.getByText(/Failed to load revenue/));
    expect(container.firstChild).toHaveClass("animate-spin-border-red-shimmering");
  });
});
```

- [ ] **Step 2: Run to verify failure**

```bash
cd /Users/qen/Projects/recursiveloop/care_connect && npx jest RevenueStatCard.test 2>&1 | tail -10
```

Expected: fails with `Cannot find module '../RevenueStatCard'`.

- [ ] **Step 3: Create RevenueStatCard.jsx**

Create `app/frontend/features/Dashboard/RevenueStatCard.jsx`:

```jsx
import { useInvoicesSummary } from "./useDashboard";
import { DeltaBadge } from "./DeltaBadge";
import { formatMoney } from "@/features/Chat/moneyUtils";

export function RevenueStatCard() {
  const { data, isLoading, isError, refetch } = useInvoicesSummary();

  const borderClass = isLoading
    ? "animate-spin-border-success-shimmering"
    : isError
    ? "animate-spin-border-red-shimmering"
    : "cc-input-pill";

  return (
    <div className={`rounded-2xl px-4 py-4 ${borderClass}`}>
      <h3 className="text-sm font-semibold mb-3" style={{ color: "var(--cc-text)" }}>
        Revenue Today
      </h3>
      {isError ? (
        <div className="text-sm" style={{ color: "var(--cc-danger)" }}>
          Failed to load revenue{" "}
          <button onClick={() => refetch()} className="underline">Retry</button>
        </div>
      ) : (
        <dl className="space-y-1 text-sm">
          <div className="flex items-center gap-2">
            <dt className="text-zinc-500 w-28">Today</dt>
            <dd className="font-medium">
              {isLoading ? "—" : formatMoney(data.today_revenue)}
            </dd>
          </div>
          <div className="flex items-center gap-2">
            <dt className="text-zinc-500 w-28">7-day avg</dt>
            <dd className="font-medium">
              {isLoading ? "—" : formatMoney(data.trailing_7day_avg)}
            </dd>
            {!isLoading && <DeltaBadge value={data.trailing_7day_delta_pct} />}
          </div>
          <div className="flex items-center gap-2">
            <dt className="text-zinc-500 w-28">Weekday avg</dt>
            <dd className="font-medium">
              {isLoading ? "—" : formatMoney(data.same_weekday_4week_avg)}
            </dd>
            {!isLoading && <DeltaBadge value={data.same_weekday_4week_delta_pct} />}
          </div>
        </dl>
      )}
    </div>
  );
}
```

- [ ] **Step 4: Run tests**

```bash
cd /Users/qen/Projects/recursiveloop/care_connect && npx jest RevenueStatCard.test 2>&1 | tail -15
```

Expected: all 4 pass.

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Dashboard/RevenueStatCard.jsx app/frontend/features/Dashboard/__tests__/RevenueStatCard.test.jsx
git commit -m "feat: add RevenueStatCard"
```

---

## Task 6: RecentInvoicesTable (TDD)

**Files:**
- Create: `app/frontend/features/Dashboard/__tests__/RecentInvoicesTable.test.jsx`
- Create: `app/frontend/features/Dashboard/RecentInvoicesTable.jsx`

- [ ] **Step 1: Write the failing test**

Create `app/frontend/features/Dashboard/__tests__/RecentInvoicesTable.test.jsx`:

```jsx
import { render, screen, waitFor, fireEvent } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { RecentInvoicesTable } from "../RecentInvoicesTable";

function makeWrapper() {
  const qc = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return ({ children }) => (
    <QueryClientProvider client={qc}>{children}</QueryClientProvider>
  );
}

function makeInvoice(n) {
  return {
    id: `I-${n}`,
    receipt_number: `INV-00${n}`,
    recipient: { name: `Customer ${n}` },
    total: { cents: n * 1000, currency_iso: "PHP" },
    created_at: new Date(Date.now() - n * 3600000).toISOString(),
    status: "paid",
  };
}

const PAGE_1 = Array.from({ length: 10 }, (_, i) => makeInvoice(i + 1));
const PAGE_2 = [makeInvoice(11)];

beforeEach(() => {
  global.fetch = jest.fn();
  document.head.innerHTML = '<meta name="csrf-token" content="tok">';
});

describe("RecentInvoicesTable", () => {
  it("renders invoice rows from the first page", async () => {
    global.fetch.mockResolvedValueOnce({ ok: true, json: async () => PAGE_1 });
    render(<RecentInvoicesTable period="week" onPeriodChange={() => {}} />, {
      wrapper: makeWrapper(),
    });

    await waitFor(() => expect(screen.getByText("INV-001")).toBeInTheDocument());
    expect(screen.getByText("Customer 1")).toBeInTheDocument();
    expect(screen.getByText("₱10.00")).toBeInTheDocument();
  });

  it("shows Load more when first page is full (10 items)", async () => {
    global.fetch.mockResolvedValueOnce({ ok: true, json: async () => PAGE_1 });
    render(<RecentInvoicesTable period="week" onPeriodChange={() => {}} />, {
      wrapper: makeWrapper(),
    });

    await waitFor(() => screen.getByText("Load more"));
  });

  it("hides Load more when page has fewer than 10 items", async () => {
    global.fetch.mockResolvedValueOnce({ ok: true, json: async () => PAGE_2 });
    render(<RecentInvoicesTable period="week" onPeriodChange={() => {}} />, {
      wrapper: makeWrapper(),
    });

    await waitFor(() => screen.getByText("INV-0011"));
    expect(screen.queryByText("Load more")).not.toBeInTheDocument();
  });

  it("fetches next page when Load more is clicked", async () => {
    global.fetch
      .mockResolvedValueOnce({ ok: true, json: async () => PAGE_1 })
      .mockResolvedValueOnce({ ok: true, json: async () => PAGE_2 });

    render(<RecentInvoicesTable period="week" onPeriodChange={() => {}} />, {
      wrapper: makeWrapper(),
    });

    await waitFor(() => screen.getByText("Load more"));
    fireEvent.click(screen.getByText("Load more"));
    await waitFor(() => screen.getByText("INV-0011"));
  });

  it("calls onPeriodChange when dropdown changes", async () => {
    global.fetch.mockResolvedValueOnce({ ok: true, json: async () => [] });
    const onPeriodChange = jest.fn();
    render(
      <RecentInvoicesTable period="week" onPeriodChange={onPeriodChange} />,
      { wrapper: makeWrapper() }
    );

    await waitFor(() => screen.getByRole("combobox"));
    fireEvent.change(screen.getByRole("combobox"), { target: { value: "month" } });
    expect(onPeriodChange).toHaveBeenCalledWith("month");
  });

  it("shows skeleton rows while loading", () => {
    global.fetch.mockReturnValue(new Promise(() => {}));
    render(<RecentInvoicesTable period="week" onPeriodChange={() => {}} />, {
      wrapper: makeWrapper(),
    });

    expect(document.querySelectorAll(".animate-pulse").length).toBeGreaterThan(0);
  });

  it("shows empty state when no invoices returned", async () => {
    global.fetch.mockResolvedValueOnce({ ok: true, json: async () => [] });
    render(<RecentInvoicesTable period="week" onPeriodChange={() => {}} />, {
      wrapper: makeWrapper(),
    });

    await waitFor(() =>
      expect(screen.getByText(/No invoices found/)).toBeInTheDocument()
    );
  });

  it("applies animate-spin-border-red-shimmering on error", async () => {
    global.fetch.mockResolvedValueOnce({ ok: false, status: 500, json: async () => ({}) });
    const { container } = render(
      <RecentInvoicesTable period="week" onPeriodChange={() => {}} />,
      { wrapper: makeWrapper() }
    );

    await waitFor(() => screen.getByText(/Failed to load invoices/));
    expect(container.firstChild).toHaveClass("animate-spin-border-red-shimmering");
  });
});
```

- [ ] **Step 2: Run to verify failure**

```bash
cd /Users/qen/Projects/recursiveloop/care_connect && npx jest RecentInvoicesTable.test 2>&1 | tail -10
```

Expected: fails with `Cannot find module '../RecentInvoicesTable'`.

- [ ] **Step 3: Create RecentInvoicesTable.jsx**

Create `app/frontend/features/Dashboard/RecentInvoicesTable.jsx`:

```jsx
import { useRecentInvoices } from "./useDashboard";
import { formatMoney } from "@/features/Chat/moneyUtils";

const PERIODS = [
  { label: "Last week", value: "week" },
  { label: "Last two weeks", value: "two_weeks" },
  { label: "Last month", value: "month" },
  { label: "Last quarter", value: "quarter" },
];

function formatDate(iso) {
  return new Date(iso).toLocaleDateString("en-PH", {
    month: "short",
    day: "numeric",
  });
}

export function RecentInvoicesTable({ period, onPeriodChange }) {
  const {
    data,
    isLoading,
    isError,
    refetch,
    hasNextPage,
    isFetchingNextPage,
    fetchNextPage,
  } = useRecentInvoices(period);

  const invoices = data?.pages.flatMap((p) => p) ?? [];

  const borderClass = isLoading
    ? "animate-spin-border-success-shimmering"
    : isError
    ? "animate-spin-border-red-shimmering"
    : "cc-input-pill";

  return (
    <div className={`rounded-2xl px-4 py-4 ${borderClass}`}>
      <div className="flex items-center justify-between mb-4">
        <h3 className="text-sm font-semibold" style={{ color: "var(--cc-text)" }}>
          Recent Invoices
        </h3>
        <select
          value={period}
          onChange={(e) => onPeriodChange(e.target.value)}
          className="text-sm rounded px-2 py-1 border border-zinc-200 dark:border-zinc-700 bg-transparent"
        >
          {PERIODS.map((p) => (
            <option key={p.value} value={p.value}>{p.label}</option>
          ))}
        </select>
      </div>

      {isError ? (
        <div className="text-sm" style={{ color: "var(--cc-danger)" }}>
          Failed to load invoices{" "}
          <button onClick={() => refetch()} className="underline">Retry</button>
        </div>
      ) : isLoading ? (
        <div className="space-y-2">
          {Array.from({ length: 5 }).map((_, i) => (
            <div
              key={i}
              className="h-8 rounded animate-pulse bg-zinc-200 dark:bg-zinc-700"
            />
          ))}
        </div>
      ) : invoices.length === 0 ? (
        <p className="text-sm text-zinc-400">No invoices found for this period.</p>
      ) : (
        <>
          <table className="w-full text-sm">
            <thead>
              <tr className="text-left text-zinc-500 border-b border-zinc-200 dark:border-zinc-700">
                <th className="pb-2 font-medium">Receipt #</th>
                <th className="pb-2 font-medium">Customer</th>
                <th className="pb-2 font-medium text-right">Total</th>
                <th className="pb-2 font-medium">Date</th>
                <th className="pb-2 font-medium">Status</th>
              </tr>
            </thead>
            <tbody>
              {invoices.map((inv) => (
                <tr
                  key={inv.id}
                  className="border-b border-zinc-100 dark:border-zinc-800"
                >
                  <td className="py-2 font-mono text-xs">{inv.receipt_number}</td>
                  <td className="py-2">{inv.recipient?.name ?? "–"}</td>
                  <td className="py-2 text-right">{formatMoney(inv.total)}</td>
                  <td className="py-2 text-zinc-500">{formatDate(inv.created_at)}</td>
                  <td className="py-2">
                    <span className="text-xs px-2 py-0.5 rounded-full bg-green-100 text-green-700 dark:bg-green-900 dark:text-green-300">
                      {inv.status}
                    </span>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
          {hasNextPage && (
            <div className="mt-3 text-center">
              <button
                onClick={() => fetchNextPage()}
                disabled={isFetchingNextPage}
                className="text-sm text-zinc-500 hover:text-zinc-700 disabled:opacity-50"
              >
                {isFetchingNextPage ? "Loading…" : "Load more"}
              </button>
            </div>
          )}
        </>
      )}
    </div>
  );
}
```

- [ ] **Step 4: Run tests**

```bash
cd /Users/qen/Projects/recursiveloop/care_connect && npx jest RecentInvoicesTable.test 2>&1 | tail -15
```

Expected: all 7 pass.

- [ ] **Step 5: Commit**

```bash
git add app/frontend/features/Dashboard/RecentInvoicesTable.jsx app/frontend/features/Dashboard/__tests__/RecentInvoicesTable.test.jsx
git commit -m "feat: add RecentInvoicesTable with period filter and pagination"
```

---

## Task 7: DashboardPage + App.tsx wiring

**Files:**
- Create: `app/frontend/pages/DashboardPage.jsx`
- Modify: `app/frontend/App.tsx`

- [ ] **Step 1: Create DashboardPage.jsx**

Create `app/frontend/pages/DashboardPage.jsx`:

```jsx
import { useState } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { SessionsStatCard } from "@/features/Dashboard/SessionsStatCard";
import { RevenueStatCard } from "@/features/Dashboard/RevenueStatCard";
import { RecentInvoicesTable } from "@/features/Dashboard/RecentInvoicesTable";

export function DashboardPage() {
  const [period, setPeriod] = useState("week");
  const queryClient = useQueryClient();

  function handleRefresh() {
    queryClient.invalidateQueries({ queryKey: ["dashboard"] });
  }

  return (
    <div className="mx-auto max-w-5xl px-4 py-8 space-y-6">
      <div className="flex items-center justify-between">
        <h1 className="text-xl font-semibold" style={{ color: "var(--cc-text)" }}>
          Dashboard
        </h1>
        <button
          onClick={handleRefresh}
          className="text-sm px-3 py-1.5 rounded-lg transition"
          style={{
            background: "var(--cc-accent)",
            color: "var(--cc-accent-text)",
          }}
        >
          ↻ Refresh
        </button>
      </div>
      <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
        <SessionsStatCard />
        <RevenueStatCard />
      </div>
      <RecentInvoicesTable period={period} onPeriodChange={setPeriod} />
    </div>
  );
}
```

- [ ] **Step 2: Wire up in App.tsx**

In `app/frontend/App.tsx`, add the import at the top with the other page imports:

```tsx
import { DashboardPage } from "@/pages/DashboardPage";
```

Replace the stub route:

```tsx
// Before
<Route path="/dashboards" element={<div>Dashboard</div>} />

// After
<Route path="/dashboards" element={<DashboardPage />} />
```

- [ ] **Step 3: Run all dashboard tests**

```bash
cd /Users/qen/Projects/recursiveloop/care_connect && npx jest features/Dashboard 2>&1 | tail -20
```

Expected: all tests pass (DeltaBadge + SessionsStatCard + RevenueStatCard + RecentInvoicesTable).

- [ ] **Step 4: Commit**

```bash
git add app/frontend/pages/DashboardPage.jsx app/frontend/App.tsx
git commit -m "feat: wire up DashboardPage at /dashboards"
```
