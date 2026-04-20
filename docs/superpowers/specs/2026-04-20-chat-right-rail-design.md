# Chat Right-Rail Redesign (Option 1) — Design Spec

**Date:** 2026-04-20
**Status:** Draft — awaiting user review
**Scope:** Remove the ChatBox toolbar; introduce a persistent right icon rail with routed aside panels; introduce a scoped theme-token system covering new components + the ChatBox surface; add a 1-second press-and-hold confirmation gesture for the Send and Clear buttons.

---

## 1. Purpose & Motivation

The ChatBox toolbar (queue, cash register, providers, analytics, clear) is currently gated behind input focus and obscures the conversation when visible. Badges — the most valuable ambient signal in the toolbar — are hidden until the user taps the input. This spec replaces that mechanism with a **permanent right icon rail** whose buttons navigate to routed panels rendered in the existing `<aside>`. The change promotes badges to always-visible ambient awareness, gives every destination a URL, and consolidates close/close-all navigation into a single rail affordance.

As a second, tightly scoped concern, the new rail, aside panels, and the ChatBox surface are authored against CSS custom-property design tokens. A future theme-switcher can retarget all tokenised components without touching the components themselves. No new palette is introduced in this spec — tokens default to the exact colours used today.

---

## 2. Non-Goals

- No changes to `AppSidebar`, `AppSidebarLayout`, `Logo`, navbar.
- No changes to `Conversation/` (bubbles, avatars, thinking indicator, scroll behaviour, virtualisation).
- No changes to `OrderCheckoutPanel`, `OrderPaymentPanel`, `InvoicePanel` internals — existing routes preserved verbatim.
- No new analytics backend, data, or charts — Analytics is a stub panel ("Coming soon").
- No theme picker UI. Tokens are defined and consumed; switching themes is left to a follow-up spec.
- No keyboard-gesture changes. `Enter` still submits instantly; hold-to-confirm applies to pointer interactions only.
- No visual regressions. Token defaults replicate today's colours exactly; the expected diff after this spec is architectural, not aesthetic.

---

## 3. Architecture Overview

### 3.1 File map

```
app/frontend/
├── App.tsx                              (modified: add rail routes)
├── pages/
│   └── ChatPage.tsx                     (modified: add <RightRail/>, reflow)
├── stylesheets/
│   └── theme.css                        (NEW — token definitions)
└── features/Chat/
    ├── index.jsx                        (unchanged)
    ├── Header.tsx                       (unchanged)
    ├── Box/
    │   ├── index.jsx                    (modified — drop toolbar, inline Clear, hold gesture)
    │   ├── Toolbar.jsx                  (DELETED)
    │   ├── QueuedCustomersDropup.jsx    (DELETED — content lifted to QueueList)
    │   ├── CheckingOutOrdersDropup.jsx  (DELETED — content lifted to OrderList)
    │   ├── ProvidersDropup.jsx          (DELETED — content lifted to ProviderList)
    │   ├── CashRegisterIcon.jsx         (MOVED → RightRail/)
    │   ├── QueueIcon.jsx                (MOVED → RightRail/)
    │   ├── ClearChatIcon.jsx            (stays, referenced by new ClearButton)
    │   ├── ClearButton.jsx              (NEW — inline, hold-to-clear)
    │   ├── SendButton.jsx               (modified — hold-to-submit, tokenised)
    │   ├── HoldProgressBar.jsx          (NEW — top-of-pill progress indicator)
    │   ├── useHoldGesture.js            (NEW — shared hook)
    │   └── useEditorHasText.js          (NEW — hook lifted from Toolbar.jsx)
    ├── RightRail/                       (NEW)
    │   ├── index.jsx
    │   ├── RailIcon.jsx
    │   ├── CashRegisterIcon.jsx
    │   ├── QueueIcon.jsx
    │   └── __tests__/
    ├── QueuePanel/                      (NEW)
    │   ├── index.jsx
    │   ├── QueueList.jsx                (lifted from QueuedCustomersDropup)
    │   └── __tests__/
    ├── OrdersPanel/                     (NEW — "Register" in UI, "Orders" in code)
    │   ├── index.jsx
    │   ├── OrderList.jsx                (lifted from CheckingOutOrdersDropup)
    │   └── __tests__/
    ├── ProvidersPanel/                  (NEW)
    │   ├── index.jsx
    │   ├── ProviderList.jsx             (lifted from ProvidersDropup)
    │   └── __tests__/
    ├── AnalyticsPanel/                  (NEW — stub)
    │   ├── index.jsx
    │   └── __tests__/
    └── PanelShell.jsx                   (NEW — shared aside wrapper)
```

### 3.2 Route model

Flat sibling routes under `/`. Collision rule: clicking a rail icon navigates immediately, replacing whatever panel is currently in the aside.

```
/                               → ChatPage, no aside
/queue                          → ChatPage + QueuePanel
/register                       → ChatPage + OrdersPanel
/providers                      → ChatPage + ProvidersPanel
/analytics                      → ChatPage + AnalyticsPanel (stub)
/checkout/:orderIds             → ChatPage + OrderCheckoutPanel     (existing — unchanged)
/checkout/:orderIds/payment     → ChatPage + OrderPaymentPanel      (existing — unchanged)
/invoice/:invoiceId             → ChatPage + InvoicePanel           (existing — unchanged)
```

Navigating from `/register` to an order uses `navigate('/checkout/:ids')` (today's behaviour) — the aside swaps content, and the rail's Register icon loses its active styling because `/checkout/*` is not a rail destination. This is intentional.

### 3.3 Data flow

`CareAppContext` remains the single source of truth for `products`, `orders`, `invoices`, `services`, `customers`, `providers`. No new state, no new API. The rail and every panel read from the same context using the same selectors already in `CareAppContext.jsx`:

- `filterCustomersByBookings(customers, ['Upcoming', 'In session'], ...)` → Queue badge count + QueueList content.
- `filterOrdersByStatus(orders, 'checking_out')` → Register badge count + OrderList content.
- `providers.size` → Providers badge count; `providers` passed directly to ProviderList.

### 3.4 ChatPage layout

```jsx
<article className="flex h-full flex-col">
  <div className="flex flex-auto min-h-0">
    <div className="prose dark:prose-invert mx-auto w-full max-w-5xl flex-auto min-w-0 print:hidden">
      <Chat />
    </div>

    {outlet && (
      <aside
        className="
          flex flex-col bg-[var(--cc-panel-bg)]
          xl:w-[360px] xl:flex-shrink-0 xl:p-4 xl:sticky xl:top-0 xl:self-start xl:h-[calc(90vh-1rem)]
          max-xl:absolute max-xl:inset-y-0 max-xl:right-14 max-xl:left-0 max-xl:z-10 max-xl:p-4
        "
      >
        {/*
          ≥1280px (xl): relative, 360px wide, side-by-side with chat.
          <1280px:       absolute, spans from left edge to just-left-of-rail, covering chat.
          Explicit bg ensures fullscreen opacity (chat is behind).
        */}
        <Outlet />
      </aside>
    )}

    <RightRail />    {/* always mounted, w-14, sticky */}
  </div>
</article>
```

### 3.5 Responsive rules

- **≥1280px (desktop):** `[ chat | aside 360 | rail 56 ]` side-by-side.
- **<1280px (tablet):** rail stays on the right; aside is **full-screen**, covering the entire chat area when open. Chat input is inaccessible while aside is open — user dismisses via rail close (`×`), rail-icon toggle, or `Esc`.
- Target devices: desktop + landscape tablet. Phone/narrow portrait is out of scope.

---

## 4. RightRail Component

### 4.1 Dimensions & position

- Width: `w-14` (56px).
- Height: full viewport (sticky, `top-0`, `h-screen`).
- Background: `var(--cc-rail-bg)`, left border: `1px solid var(--cc-rail-border)`.
- Position: rightmost column of the ChatPage layout, always mounted.

### 4.2 Icon order (top → bottom)

1. Queue (`QueueIcon`) → `/queue`
2. Register (`CashRegisterIcon`) → `/register`
3. Providers (`IdentificationIcon` from heroicons) → `/providers`
4. Analytics (`ChartBarIcon` from heroicons) → `/analytics`
5. *flex-grow spacer*
6. Divider (`1px` horizontal rule, `var(--cc-rail-border)`)
7. Close (`×` via `XMarkIcon`) — conditional

### 4.3 States

Each icon is a `<NavLink>` in a `h-16` cell (hit target). Icon is `size-6` centred.

| State | Condition | Icon colour | Cell bg | Left accent bar |
|---|---|---|---|---|
| idle-muted | count = 0 & not active | `--cc-rail-icon-muted` | transparent | none |
| idle-lit | count > 0 & not active | `--cc-rail-icon` | transparent | none |
| hover | pointer over cell | `--cc-rail-icon-hover` | `--cc-rail-icon-hover-bg` | none |
| active | current route matches | `--cc-rail-icon-active` | `--cc-rail-icon-active-bg` | `3px`, `var(--cc-accent)` |

Analytics has no badge and therefore no "lit" state — always uses `--cc-rail-icon` regardless of data, except when active.

### 4.4 Badge

- Rendered via shared `RailIcon` component.
- Visible only when `count > 0`.
- Position: top-right of cell, small pill.
- Size: `h-5 min-w-5` with `px-1`, `text-[10px] font-bold`.
- Colours: `--cc-badge-bg`, `--cc-badge-text`.
- Text: numeric, `count > 99 ? '99+' : String(count)`.

### 4.5 Close button (rail bottom)

- Visible when `useOutlet()` returns truthy (any aside route active).
- Invisible via `opacity-0 pointer-events-none` (no layout shift) otherwise.
- Click → `navigate('/')`.
- `Esc` key listener (attached while visible) → same behaviour.
- Colours: `--cc-rail-icon-muted` idle, `--cc-rail-icon-hover` on hover. (Close is not destructive — no data loss — so it does not use `--cc-danger`; that token is reserved for Clear Chat and anything that permanently discards input.)

### 4.6 Accessibility

- Each `NavLink` has `aria-label` that includes the count when present: `"Queue, 3 waiting"`, `"Register, 2 orders"`, etc.
- Active state exposed via `aria-current="page"`.
- Close button has `aria-label="Close panel"`.
- `title` attributes present on every icon.
- Tab order: Queue → Register → Providers → Analytics → Close.

### 4.7 Theme tokens used

```
--cc-rail-bg
--cc-rail-border
--cc-rail-icon
--cc-rail-icon-muted
--cc-rail-icon-hover
--cc-rail-icon-hover-bg
--cc-rail-icon-active
--cc-rail-icon-active-bg
--cc-accent
--cc-badge-bg
--cc-badge-text
--cc-focus-ring
--cc-danger
```

---

## 5. Aside Panel System

### 5.1 PanelShell (shared wrapper)

Props: `title: string`, `count?: number`, `footer?: ReactNode`, `children: ReactNode`.

```
┌─ <PanelShell> ────────────────┐
│ ┌─ header (sticky) ────────┐  │
│ │ TITLE · COUNT            │  │   (count shown only if provided)
│ └──────────────────────────┘  │
│ ┌─ body (scroll) ──────────┐  │
│ │ {children}               │  │
│ └──────────────────────────┘  │
│ ┌─ footer (sticky, opt) ───┐  │
│ │ {footer}                 │  │
│ └──────────────────────────┘  │
└───────────────────────────────┘
```

- Header: `text-xs uppercase tracking-wider text-[var(--cc-panel-header-text)]`, bottom border `var(--cc-panel-divider)`.
- Body: `flex-1 overflow-y-auto`.
- Footer: bordered top, background same as panel.
- Panel bg: `var(--cc-panel-bg)`, border: `var(--cc-panel-border)`.
- No `[×]` in header — close lives in the rail.

### 5.2 QueuePanel (`/queue`)

- Reads `customers` from `useCareApp()`.
- Derives `bookings = filterCustomersByBookings(customers, ['Upcoming', 'In session'], (b, _c) => b)`.
- Renders `<PanelShell title="Queue" count={bookings.size} footer={<QueueStats .../>}><QueueList bookings={bookings}/></PanelShell>`.
- **Empty state:** if `bookings.size === 0`, render centred muted text "No one in queue" using `var(--cc-panel-empty-text)`.

### 5.3 OrdersPanel (`/register`)

- Reads `orders` from `useCareApp()`.
- Derives `checking_out = filterOrdersByStatus(orders, 'checking_out')`.
- Renders `<PanelShell title="Register" count={checking_out.size}><OrderList orders={checking_out} onCheckout={(ids) => navigate('/checkout/'+[...ids].join(','))}/></PanelShell>`.
- OrderList preserves today's dropup internals: checkbox per order, running total in footer, "Checkout" button disabled when no selection. Selected-total computed via existing `formatMoney` util.
- **Empty state:** "No orders to check out."
- **Existing flow preserved:** clicking Checkout still navigates to `/checkout/:ids` — aside swaps to `OrderCheckoutPanel`.

### 5.4 ProvidersPanel (`/providers`)

- Reads `providers` from `useCareApp()`.
- Renders `<PanelShell title="Providers" count={providers.size} footer={<ProviderStats .../>}><ProviderList providers={providers}/></PanelShell>`.
- ProviderList preserves today's dropup internals: In-session section (with customer + service + timestamp) and Available section.
- **Empty state:** "No providers on duty."

### 5.5 AnalyticsPanel (`/analytics`) — stub

- Renders `<PanelShell title="Analytics">` with a centred card:

```
┌─────────────────────────────┐
│        📊                   │
│     Coming soon             │
│                             │
│  Revenue, queue wait times, │
│  and session throughput are │
│  on the roadmap.            │
└─────────────────────────────┘
```

- No data reads, no selectors, no actions.
- No footer.

### 5.6 Theme tokens added

```
--cc-panel-bg
--cc-panel-border
--cc-panel-divider
--cc-panel-header-text
--cc-panel-empty-text
```

---

## 6. ChatBox Changes

### 6.1 Deletions

- `Box/Toolbar.jsx` deleted in full.
- In `Box/index.jsx`: remove `showToolbar` state, `handleFocusChange`, the click-outside effect, `justSubmittedRef`, and the `FocusTrackerPlugin` import + mount (no other consumer of the plugin).

### 6.2 Inline Clear button

New component `Box/ClearButton.jsx`:

- Uses `useEditorHasText()` hook (lifted from the old `Toolbar.jsx`).
- Renders nothing when `!hasText`.
- Otherwise renders a `size-8` button positioned left of `SendButton` inside the input pill.
- On successful hold completion, clears the editor content via Lexical's `$getRoot().clear()` + `$createParagraphNode()` and refocuses the editor.
- Uses `useHoldGesture({ duration: 1000, onComplete })` (§6.4).
- Icon: `ClearChatIcon` at `size-5`.
- Colours: `var(--cc-input-icon-muted)` idle, `var(--cc-danger)` hover.

### 6.3 Send button (modified)

`Box/SendButton.jsx` refactored to use `useHoldGesture` instead of a click handler. Pointer-only:

- `onSubmit` fires **only** when the hold completes (progress reaches 1.0).
- Disabled when editor is empty (same rule as today).
- Keyboard: `Enter` still submits instantly via `SubmitPlugin` (unchanged).
- Colours migrated to `var(--cc-accent)`, `var(--cc-accent-hover)`, `var(--cc-accent-disabled)`, `var(--cc-accent-text)`.

### 6.4 `useHoldGesture` (shared hook)

```
useHoldGesture({
  duration: 1000,     // ms
  onComplete: () => {},
  disabled: boolean,
}) ⇒ {
  progress: number,           // 0.0 → 1.0, live via RAF
  isActive: boolean,
  action: 'idle' | 'holding',
  handlers: {
    onPointerDown,
    onPointerUp,
    onPointerLeave,
    onPointerCancel,
  },
}
```

- `onPointerDown` starts a RAF loop that updates `progress` based on `Date.now() - startTime`.
- Reaching `progress >= 1` calls `onComplete` once and resets state on the next tick.
- `onPointerUp` / `onPointerLeave` / `onPointerCancel` before completion cancels and resets.
- Typing into the input or scrolling the conversation **does not** cancel (explicit decision).
- `disabled: true` makes all handlers no-ops and forces `progress = 0`.

### 6.5 HoldProgressBar

- Rendered at the top edge of the input pill as an absolutely positioned strip (`top-0`, `left-0`, `right-0`, `h-[2px]`).
- Visible only when any hold is in progress (clear or submit).
- Bar fills left → right proportional to `progress`.
- Colour tied to action:
  - Submit hold: `var(--cc-accent)`
  - Clear hold: `var(--cc-danger)`
- Ownership: the two buttons report their hold state to the parent `ChatBox` (via a small shared context, `HoldStateContext`, scoped to the ChatBox). `HoldProgressBar` subscribes to it. Only one hold can be active at a time (starting a second one cancels the first).

### 6.6 Button feedback during hold

- Button that is currently held: `scale-95 opacity-80` transition.
- Other buttons: unchanged.

### 6.7 Accessibility

- Each holdable button has `aria-label` indicating the gesture, e.g. `"Hold to send (1 second)"`, `"Hold to clear (1 second)"`.
- `HoldProgressBar` has `role="progressbar"`, `aria-valuenow={Math.round(progress * 100)}`, `aria-valuemin=0`, `aria-valuemax=100`, `aria-label` matching the active action.
- On completion, `aria-live="polite"` announcement: "Sending…" or "Cleared".
- First-session tooltip ("Hold to confirm") is nice-to-have but out of scope for this spec.

### 6.8 Input-pill tokenisation

The outer flex container in `Box/index.jsx` drops its hardcoded colour classes (`bg-zinc-100 dark:bg-zinc-800 border-zinc-700 dark:border-zinc-700`) and adopts the utility class `cc-input-pill` defined in the theme layer (§7.4):

```jsx
<div className="cc-input-pill flex items-end gap-2 rounded-2xl px-4 py-2 relative transition-colors"
     onClick={() => focusRef.current?.()}>
  {/* … */}
</div>
```

`cc-input-pill` encapsulates the three tokens involved: `--cc-input-bg` (background), `--cc-input-border` (default border), and `--cc-input-border-focus` (applied via `:focus-within`). This keeps the consumer JSX lean and the token coupling localised to one class.

`CyclingPlaceholder` and the editable region use inline token references for their single-property concerns:

```jsx
<CyclingPlaceholder style={{ color: 'var(--cc-input-placeholder)' }} />
<ContentEditable
  className="outline-none [&>p]:m-0"
  style={{ color: 'var(--cc-input-text)' }}
/>
```

### 6.9 Theme tokens added

```
--cc-app-bg
--cc-input-bg
--cc-input-border
--cc-input-border-focus
--cc-input-text
--cc-input-placeholder
--cc-input-icon-muted
--cc-input-icon-hover-bg
--cc-accent-hover
--cc-accent-disabled
--cc-accent-text
--cc-danger
```

---

## 7. Theme Token System

### 7.1 Location & loading

New file: `app/frontend/stylesheets/theme.css`. Imported once from the top of the entry stylesheet (alongside Tailwind's base/components/utilities).

### 7.2 Default theme (light)

Declared under `:root`. Values map exactly to today's palette (see `application.css` equivalents and existing Tailwind usage in `Box/index.jsx`, `Toolbar.jsx`, dropups):

```css
:root {
  --cc-rail-bg:              theme(colors.zinc.50);
  --cc-rail-border:          theme(colors.zinc.200);
  --cc-rail-icon:            theme(colors.teal.500);
  --cc-rail-icon-muted:      theme(colors.zinc.400);
  --cc-rail-icon-hover:      theme(colors.teal.600);
  --cc-rail-icon-hover-bg:   theme(colors.zinc.100);
  --cc-rail-icon-active:     theme(colors.teal.600);
  --cc-rail-icon-active-bg:  theme(colors.teal.50);

  --cc-badge-bg:             theme(colors.red.400);
  --cc-badge-text:           theme(colors.white);

  --cc-panel-bg:             theme(colors.white);
  --cc-panel-border:         theme(colors.zinc.200);
  --cc-panel-divider:        theme(colors.zinc.200 / 60%);
  --cc-panel-header-text:    theme(colors.zinc.500);
  --cc-panel-empty-text:     theme(colors.zinc.400);

  --cc-app-bg:               theme(colors.zinc.50);

  --cc-input-bg:             theme(colors.zinc.100);
  --cc-input-border:         theme(colors.zinc.700);
  --cc-input-border-focus:   theme(colors.teal.500);
  --cc-input-text:           theme(colors.zinc.900);
  --cc-input-placeholder:    theme(colors.zinc.400);
  --cc-input-icon-muted:     theme(colors.zinc.400);
  --cc-input-icon-hover-bg:  theme(colors.zinc.200);

  --cc-accent:               theme(colors.teal.500);
  --cc-accent-hover:         theme(colors.teal.600);
  --cc-accent-disabled:      theme(colors.teal.300);
  --cc-accent-text:          theme(colors.white);
  --cc-focus-ring:           theme(colors.teal.500 / 40%);

  --cc-danger:               theme(colors.red.400);
}
```

### 7.3 Dark theme variant

Declared under `.dark` (Tailwind's existing `darkMode: 'class'` convention):

```css
.dark {
  --cc-rail-bg:              theme(colors.zinc.900);
  --cc-rail-border:          theme(colors.zinc.800);
  --cc-rail-icon:            theme(colors.teal.400);
  --cc-rail-icon-muted:      theme(colors.zinc.500);
  --cc-rail-icon-hover:      theme(colors.teal.300);
  --cc-rail-icon-hover-bg:   theme(colors.zinc.800);
  --cc-rail-icon-active:     theme(colors.teal.300);
  --cc-rail-icon-active-bg:  theme(colors.teal.900 / 40%);

  --cc-panel-bg:             theme(colors.zinc.800);
  --cc-panel-border:         theme(colors.zinc.700);
  --cc-panel-divider:        theme(colors.zinc.700 / 60%);
  --cc-panel-header-text:    theme(colors.zinc.400);
  --cc-panel-empty-text:     theme(colors.zinc.500);

  --cc-app-bg:               theme(colors.zinc.900);

  --cc-input-bg:             theme(colors.zinc.800);
  --cc-input-border:         theme(colors.zinc.700);
  --cc-input-border-focus:   theme(colors.teal.400);
  --cc-input-text:           theme(colors.white);
  --cc-input-placeholder:    theme(colors.zinc.500);
  --cc-input-icon-muted:     theme(colors.zinc.500);
  --cc-input-icon-hover-bg:  theme(colors.zinc.700 / 50%);

  --cc-accent-hover:         theme(colors.teal.400);
  --cc-accent-disabled:      theme(colors.teal.800);
  --cc-focus-ring:           theme(colors.teal.400 / 50%);

  /* tokens not redeclared here inherit from :root (e.g., --cc-badge-bg, --cc-accent, --cc-accent-text, --cc-danger) */
}
```

### 7.4 Consumer patterns

- **Inline arbitrary Tailwind:** `className="bg-[var(--cc-accent)] hover:bg-[var(--cc-accent-hover)]"`.
- **Shared utility layer** for repeated combos:
  ```css
  @layer components {
    .cc-panel {
      background: var(--cc-panel-bg);
      border: 1px solid var(--cc-panel-border);
    }
    .cc-input-pill {
      background: var(--cc-input-bg);
      border: 1px solid var(--cc-input-border);
    }
    .cc-input-pill:focus-within { border-color: var(--cc-input-border-focus); }
  }
  ```

### 7.5 Future theme switcher (out of scope)

The contract is already in place: apply an additional class (e.g. `theme-midnight`) at the `<html>` level and redeclare the same tokens. A follow-up spec will add the provider, the picker UI, and the persistence mechanism.

### 7.6 Explicitly NOT tokenised in this spec

- `AppSidebar`, `AppSidebarLayout`, `Logo`, navbar.
- `Chat/Header.tsx`.
- `Conversation/` children (bubbles, avatars, typing indicator, data tables, scroll UI).
- `OrderCheckoutPanel`, `OrderPaymentPanel`, `InvoicePanel` internals.
- Autocomplete plugin dropdown styling.

These keep their current Tailwind classes. Widening scope is a separate spec.

---

## 8. Interaction Specifications

### 8.1 Hold-to-confirm parameters

| Parameter | Value |
|---|---|
| Duration | 1000ms |
| Sampling | `requestAnimationFrame` loop, `progress = elapsed / duration` |
| Cancel triggers | pointer-up, pointer-leave, pointer-cancel |
| Non-cancel events | typing in input, conversation scroll |
| Keyboard | unchanged — `Enter` submits instantly via `SubmitPlugin` |
| Concurrency | only one hold at a time; starting a second cancels the first |
| Feedback | progress bar (top of pill, 2px) + button scale-95/opacity-80 |
| Progress bar colour | submit: `--cc-accent`; clear: `--cc-danger` |

### 8.2 Rail navigation

| Action | Behaviour |
|---|---|
| Click rail icon (inactive route) | `navigate(to)`, aside opens/swaps |
| Click rail icon (already active) | `navigate('/')`, aside closes |
| Click rail close (`×`) | `navigate('/')` |
| Press `Esc` while aside open | `navigate('/')` |
| Click aside content | no special behaviour unless the content itself navigates |

### 8.3 Initial states

- Cold page load on `/` with no data: all rail icons muted, no badges, close hidden, no aside. Assistant renders its standard greeting inside the chat.
- Cold page load on `/queue` with data: Queue icon active, accent bar, badge showing count, QueuePanel visible in aside, close visible at rail bottom.

---

## 9. Testing Strategy

### 9.1 Ported tests

Three existing test files move with their content:

| From | To |
|---|---|
| `Box/__tests__/QueuedCustomersDropup.test.jsx` | `QueuePanel/__tests__/QueueList.test.jsx` |
| `Box/__tests__/CheckingOutOrdersDropup.test.jsx` | `OrdersPanel/__tests__/OrderList.test.jsx` |
| `Box/__tests__/ProvidersDropup.test.jsx` | `ProvidersPanel/__tests__/ProviderList.test.jsx` |

Assertions are preserved — the list-body components render identically outside their old floating-shell context.

### 9.2 New tests

**`RightRail/__tests__/index.test.jsx`**
- Renders four `NavLink`s and a close slot.
- Badge visibility by count (0 → hidden; n → shown; 100 → "99+").
- Active route exposes `aria-current="page"` on matching NavLink.
- Close is hidden on `/`, visible on `/queue`.
- Clicking a rail icon updates `location.pathname`.
- Pressing `Esc` while aside is open navigates to `/`.

**`RightRail/__tests__/RailIcon.test.jsx`**
- Forwards `aria-label`, badge renders when `badge > 0`.
- `NavLink` receives the correct `to` prop.

**`QueuePanel/__tests__/index.test.jsx`**
- Renders `QueueList` with filtered bookings from mock `CareAppContext`.
- Empty state renders when no matching bookings.
- Header does not contain a close affordance (regression guard).

**`OrdersPanel/__tests__/index.test.jsx`**
- Renders `OrderList` with `checking_out`-filtered orders.
- Selecting orders + clicking Checkout calls `navigate('/checkout/:ids')`.

**`ProvidersPanel/__tests__/index.test.jsx`**
- Renders `ProviderList` with context providers.
- Section order: In session first, Available second.

**`AnalyticsPanel/__tests__/index.test.jsx`**
- Renders the "Coming soon" heading.

**`Box/__tests__/index.test.jsx`** (modified)
- Toolbar-related assertions removed.
- Clear button visibility: absent when empty, present when input has text.
- Hold-to-clear: ≥1000ms hold clears editor; <1000ms hold does not.
- Hold-to-submit: `onSubmit` fires only after ≥1000ms hold, not on short press.
- Pointer-leave cancels hold.
- `Enter` still submits instantly (keyboard path preserved).
- Progress bar renders during hold only, `aria-valuenow` increases, `data-action` reflects submit vs clear.

**`Box/__tests__/useHoldGesture.test.jsx`**
- Uses Jest fake timers.
- `progress` advances with simulated RAF.
- Pointer-up before threshold → `onComplete` not called; state resets.
- Pointer-up after threshold → `onComplete` called once.
- Pointer-leave mid-hold cancels.
- `disabled=true` no-ops all handlers.

**ChatPage integration**
- Mount `<App/>` in `MemoryRouter` at `/`, `/queue`, `/register` and assert rail + aside composition.
- Click Register icon from `/` → `/register`, OrdersPanel visible.
- Click active icon → `/`, aside gone.

### 9.3 Out of scope for tests

- CSS variable values and theme variants (no unit-test value; covered by visual QA).
- Responsive breakpoints (JSDOM does not resolve media queries meaningfully).
- `Conversation/`, `OrderCheckoutPanel`, `OrderPaymentPanel`, `InvoicePanel`, `AppSidebar` — unchanged, existing tests unaffected.

### 9.4 Coverage target

- Ported list components: match current coverage line-for-line (no regression).
- New rail/panel shells: ≥90% lines (surfaces are small).
- `useHoldGesture`: ≥95% — high-value shared primitive.

---

## 10. Migration / Rollout

1. Land under a single feature branch; no feature flag (the scope is isolated to the Chat feature).
2. Because token defaults replicate today's palette, there is no visual diff. Deploy without staging preview gating.
3. Delete the old Toolbar and dropup files in the same PR — no grace period, no fallbacks.
4. Ported tests + new tests must all pass before merge. RuboCop/ESLint clean.

---

## 11. Risks & Open Questions

- **Lexical editor state during hold-to-clear:** need to confirm `editor.update(() => { $getRoot().clear(); $getRoot().append($createParagraphNode()) })` is safe to call from a pointer handler outside React's event system. Implementation will verify.
- **Rail + aside at exactly 1280px:** border case where the viewport is on the boundary. Chrome's behaviour with `xl:` breakpoints should be deterministic, but hand-test on a tablet at `1280px` and `1279px`.
- **`Esc` listener scope:** must be attached only when aside is open, detached otherwise, to avoid intercepting `Esc` when other UI (modals, autocomplete) uses it.
- **Concurrent holds on touch devices:** two fingers on two buttons simultaneously — current design cancels the earlier hold when the second starts. Verify this matches POS ergonomic expectations.

---

## 12. Summary of Decisions

| # | Question | Decision |
|---|---|---|
| 1 | Route structure | Flat sibling routes; collision rule (i) — rail click replaces aside |
| 2 | Analytics scope | Stub panel ("Coming soon") |
| 3 | Responsive | Rail always visible; desktop + tablet; aside fullscreen <1280px |
| 4 | Theming scope | B — new components + ChatBox surface/controls |
| 5 | Panel reuse | A — extract list bodies; delete old dropups |
| 6 | Hold gesture keyboard behaviour | Pointer-only; `Enter` stays instant |
| 7a | Progress bar style | Full-width, per-action colour |
| 7b | Button feedback during hold | Subtle scale/dim, no fill |
| 7c | Cancel triggers | Pointer release or leave only |
| 8 | Tablet aside behaviour | Fullscreen chat-area; rail stays visible |
| 9 | Close button placement | Rail bottom, all viewports; header `[×]` removed |
