# Catalyst UI Migration — Design

**Date:** 2026-04-18
**Scope:** Single-PR "big bang" migration of the Care Connect React SPA and server-rendered Devise auth views from the Tailwind Protocol template to the Tailwind **Catalyst** UI kit, standardized on a collapsible `SidebarLayout`.

---

## 1. Goals

1. Replace the current two-layout SPA (`ChatLayout` + `DefaultLayout`) with a single Catalyst-based `SidebarLayout` shell featuring a collapsible desktop sidebar.
2. Drop Protocol template scaffolding (API-docs pages and supporting components) that was never repurposed for Care Connect.
3. Make all Catalyst primitives available under `app/frontend/components/catalyst/` for use across the app.
4. Migrate targeted surfaces inside `features/Chat/**` to Catalyst primitives where the swap is structurally clean (Dialog, Table, Button, Input, Avatar, Popover).
5. Restyle Devise-rendered auth views (sessions, passwords, registrations, confirmations, unlocks) to match the Catalyst aesthetic, with proper light + dark mode support.
6. Eliminate light/dark theme flash on first paint across every route (SPA and server-rendered).

## 2. Decisions locked during brainstorming

| # | Question | Choice |
|---|---|---|
| Q1 | Scope | **C** — Full migration: drop Protocol docs pages + `DefaultLayout` entirely. |
| Q2 | Desktop sidebar collapse | **B** — Extend Catalyst `SidebarLayout` with collapse/expand state. |
| Q3 | Persistent desktop top-bar | **C** — Minimal: no top bar, no search, no theme toggle. Sidebar-only. |
| Q4 | Main content width | **B** — Opt-in max-width wrapper; pages choose their own width. |
| Q5 | File format / location | **B** — Use Catalyst `.jsx` as-shipped, under `app/frontend/components/catalyst/`. |
| Q6 | Sidebar header content | **B** — Workspace dropdown; real tenant-context hook deferred. |
| Q7 | Migration strategy | **Approach 1** — Big bang, single PR with staged commits. |
| Q8 | Slim styling strategy | **B** — Inline Tailwind class strings per template. |

Additional scope added after initial approval:

- Dark-mode support for server-rendered auth views (inline init script in `_base.html.slim` + `spa.html.slim`).
- Targeted migration of `features/Chat/**` primitives to Catalyst components.
- `DataTable` swap to Catalyst `Table`.
- `SendButton` swap to Catalyst `Button` with override classes.
- Dropup redesign using a new custom Catalyst `Popover` primitive.

## 3. Architecture & file layout

### 3.1 React SPA — `app/frontend/`

```
components/
├── catalyst/                        NEW — upstream Catalyst JS kit, as-shipped
│   ├── sidebar-layout.jsx           (pristine — for upstream diffability)
│   ├── sidebar.jsx, navbar.jsx, dropdown.jsx, avatar.jsx, button.jsx,
│   ├── input.jsx, dialog.jsx, table.jsx, alert.jsx, badge.jsx, switch.jsx,
│   ├── checkbox.jsx, radio.jsx, select.jsx, textarea.jsx, pagination.jsx,
│   ├── combobox.jsx, listbox.jsx, description-list.jsx, divider.jsx,
│   ├── fieldset.jsx, heading.jsx, text.jsx, auth-layout.jsx, stacked-layout.jsx
│   ├── link.jsx                     ADAPTED — wraps react-router-dom Link
│   ├── popover.jsx                  NEW (project-custom) — wraps HeadlessUI Popover
│   └── README.md                    NEW — notes which files are upstream vs custom
├── icons/                           kept as-is (28 custom feature icons)
└── (Protocol components deleted — see §7)

layouts/
├── AppSidebarLayout.tsx             NEW — extends Catalyst SidebarLayout with desktop collapse + no-max-w content wrapper
├── AppSidebar.tsx                   NEW — SidebarHeader (workspace Dropdown) + SidebarBody (nav) + SidebarFooter (account Dropdown + collapse toggle)
├── Logo.tsx                         kept — collapsed variant reused in WorkspaceDropdown
└── (ChatLayout, DefaultLayout, Header, Footer, Navigation, AppNavigation deleted)

pages/
├── ChatPage.tsx                     REWRITTEN — drop HeroPattern + Protocol prose container math
└── (11 Protocol docs pages + HomePage deleted)

App.tsx                              single-layout routing, trimmed
providers.tsx                        unchanged
```

Dependencies: no new npm installs. `@headlessui/react`, `motion`, `clsx`, `@heroicons/react` are already present. `next-themes` stays. Tailwind v4 already declares the `dark` custom variant in `styles/tailwind.css`.

Tooling touch-ups:
- `tsconfig.json` — ensure `"allowJs": true` so `.jsx` Catalyst files are consumable from `.tsx`.
- ESLint — add `app/frontend/components/catalyst/**/*` to `.eslintignore` so upstream files stay diffable against Catalyst releases.
- Vite — no changes. `@vitejs/plugin-react` handles `.jsx` + `.tsx` uniformly.

### 3.2 Server-rendered views — `app/views/`

```
layouts/
├── spa.html.slim                    update body background + dark-mode init script
├── _base.html.slim                  add dark-mode init script in <head>
└── login.html.slim                  update card ring/shadow classes; dark variants

accounts/
├── sessions/new.html.slim           already Catalyst-ish — align to lexicon
├── passwords/new.html.slim          restyle inline with lexicon
├── passwords/edit.html.slim         restyle inline with lexicon
├── registrations/new.html.slim      restyle inline with lexicon
├── confirmations/new.html.slim      restyle inline with lexicon
├── unlocks/new.html.slim            restyle inline with lexicon
└── shared/
    ├── _links.html.slim             restyle as vertical text-link stack + OAuth secondary button
    └── _error_messages.html.slim    restyle as Catalyst-style Alert
```

## 4. `AppSidebarLayout`

File: `app/frontend/layouts/AppSidebarLayout.tsx`

Rather than wrapping Catalyst's fixed-width `SidebarLayout` in workarounds, re-implement its 78-line shape in our own file with two extensions. Leave `components/catalyst/sidebar-layout.jsx` pristine for upstream diffability.

Extensions:

1. **Desktop collapse (lg+).** Sidebar width animates between `w-64` (expanded) and `w-16` (collapsed). Main content's `lg:pl-*` padding follows. Mobile slide-over behavior (`max-lg:`) is unchanged — no collapse on mobile.
2. **No content wrapper.** Drop Catalyst's `mx-auto max-w-6xl`. Each page wraps itself if it wants constrained width (e.g., Dashboard uses `max-w-6xl`; Chat goes full-width).

Collapse state:
- `useState` initialized from `localStorage.getItem('careconnect.sidebar.collapsed') === 'true'` (synchronous initializer prevents first-paint flash).
- Persisted to `localStorage` via effect.
- Exposed to children via `useSidebarCollapse()` hook (React Context).

Signature:

```tsx
export function AppSidebarLayout({
  navbar,    // mobile-only top bar content
  sidebar,   // desktop + mobile sidebar content
  children,
}: {
  navbar: React.ReactNode
  sidebar: React.ReactNode
  children: React.ReactNode
}) { ... }

export function useSidebarCollapse(): { collapsed: boolean; toggle: () => void }
```

Shape (adapted from Catalyst `sidebar-layout.jsx`):

```tsx
<SidebarCollapseContext.Provider value={{ collapsed, toggle }}>
  <div className="relative isolate flex min-h-svh w-full bg-white max-lg:flex-col lg:bg-zinc-100 dark:bg-zinc-900 dark:lg:bg-zinc-950">
    <div className={clsx(
      "fixed inset-y-0 left-0 max-lg:hidden transition-[width] duration-200",
      collapsed ? "w-16" : "w-64"
    )}>
      {sidebar}
    </div>

    <MobileSidebar open={showSidebar} close={() => setShowSidebar(false)}>
      {sidebar}
    </MobileSidebar>

    <header className="flex items-center px-4 lg:hidden">
      <div className="py-2.5">
        <NavbarItem onClick={() => setShowSidebar(true)} aria-label="Open navigation">
          <OpenMenuIcon />
        </NavbarItem>
      </div>
      <div className="min-w-0 flex-1">{navbar}</div>
    </header>

    <main className={clsx(
      "flex flex-1 flex-col pb-2 lg:min-w-0 lg:pt-2 lg:pr-2 transition-[padding] duration-200",
      collapsed ? "lg:pl-16" : "lg:pl-64"
    )}>
      <div className="grow p-6 lg:rounded-lg lg:bg-white lg:p-10 lg:shadow-xs lg:ring-1 lg:ring-zinc-950/5 dark:lg:bg-zinc-900 dark:lg:ring-white/10">
        {children}
      </div>
    </main>
  </div>
</SidebarCollapseContext.Provider>
```

## 5. `AppSidebar`

File: `app/frontend/layouts/AppSidebar.tsx`

```tsx
export function AppSidebar() {
  const { collapsed, toggle } = useSidebarCollapse()
  const { pathname } = useLocation()

  return (
    <Sidebar>
      <SidebarHeader>
        <WorkspaceDropdown collapsed={collapsed} />
      </SidebarHeader>

      <SidebarBody>
        <SidebarSection>
          {NAV_ITEMS.map(({ href, title, icon: Icon }) => (
            <SidebarItem key={href} href={href} current={isActive(pathname, href)}>
              <Icon />
              {!collapsed && <SidebarLabel>{title}</SidebarLabel>}
            </SidebarItem>
          ))}
        </SidebarSection>
      </SidebarBody>

      <SidebarFooter>
        <AccountDropdown collapsed={collapsed} />
        <CollapseToggle collapsed={collapsed} onClick={toggle} />
      </SidebarFooter>
    </Sidebar>
  )
}
```

Navigation items (same five as today; icons from `@heroicons/react/20/solid`):

```ts
const NAV_ITEMS = [
  { title: "Assistant",  href: "/",          icon: ChatBubbleLeftRightIcon },
  { title: "Dashboard",  href: "/dashboards", icon: ChartBarSquareIcon },
  { title: "Staff",      href: "/staff",     icon: UserCircleIcon },
  { title: "Customers",  href: "/customers", icon: UsersIcon },
  { title: "Catalogs",   href: "/catalogs",  icon: SwatchIcon },
]
```

`isActive(pathname, href) = href === "/" ? pathname === "/" : pathname.startsWith(href)`.

### 5.1 `WorkspaceDropdown` (sidebar header)

Catalyst `Dropdown` + `DropdownButton` + `DropdownMenu`.
- Expanded: `Avatar` + org name + chevron.
- Collapsed: `Avatar` only, centered.
- Placeholder data for now (static "Care Connect" + placeholder avatar). Follow-up PR wires a real `useCurrentOrganization()` hook.
- Menu items (placeholder): "Organization settings", divider, "Switch organization" (disabled).

### 5.2 `AccountDropdown` (sidebar footer)

- Expanded: `Avatar` + account email + chevron.
- Collapsed: `Avatar` only.
- Menu: "My profile", "Settings", divider, "Theme" submenu (Light/Dark/System → calls `setTheme()` from `next-themes`), divider, "Sign out" (posts to `/accounts/sign_out`).
- Placeholder account data; follow-up PR wires `useCurrentAccount()`.

### 5.3 `CollapseToggle`

Small right-aligned button below `AccountDropdown`.
- Expanded: `ArrowLeftEndOnRectangleIcon`.
- Collapsed: `ArrowRightEndOnRectangleIcon`.

## 6. Catalyst `Link` adapter

File: `app/frontend/components/catalyst/link.jsx` (replaces Catalyst's TODO stub).

```jsx
import * as Headless from '@headlessui/react'
import React, { forwardRef } from 'react'
import { Link as RouterLink } from 'react-router-dom'

export const Link = forwardRef(function Link({ href, to, ...props }, ref) {
  const target = to ?? href
  const isExternal =
    typeof target === 'string' &&
    (target.startsWith('http://') ||
     target.startsWith('https://') ||
     target.startsWith('mailto:') ||
     target.startsWith('tel:'))

  return (
    <Headless.DataInteractive>
      {isExternal ? (
        <a href={target} ref={ref} {...props} />
      ) : (
        <RouterLink to={target} ref={ref} {...props} />
      )}
    </Headless.DataInteractive>
  )
})
```

- Accepts both `href` (Catalyst convention) and `to` (react-router convention); callers can use either.
- `Headless.DataInteractive` preserved — propagates `data-hover` / `data-active` state from HeadlessUI controls.
- External URLs fall back to plain `<a>`.
- `forwardRef` kept — Catalyst uses refs for focus management in dropdowns.

Ripple: `button.jsx`, `dropdown.jsx`, `sidebar.jsx`, `pagination.jsx` all import `./link`. They now route client-side automatically. No consumer changes needed.

## 7. What gets deleted

**Layouts (`app/frontend/layouts/`):** `ChatLayout.tsx`, `DefaultLayout.tsx`, `Header.tsx`, `Footer.tsx`, `Navigation.tsx`, `AppNavigation.tsx` (rewritten as `AppSidebar.tsx`). `Logo.tsx` kept.

**Pages (`app/frontend/pages/`):** `QuickstartPage.tsx`, `SdksPage.tsx`, `AuthenticationPage.tsx`, `PaginationPage.tsx`, `ErrorsPage.tsx`, `WebhooksPage.tsx`, `ContactsPage.tsx`, `ConversationsPage.tsx`, `MessagesPage.tsx`, `GroupsPage.tsx`, `AttachmentsPage.tsx`, `HomePage.tsx`. `ChatPage.tsx` rewritten (§8).

**Protocol components (`app/frontend/components/`):** `Heading.tsx`, `Prose.tsx`, `Code.tsx`, `Tag.tsx`, `Resources.tsx`, `Guides.tsx`, `Feedback.tsx`, `mdx.tsx`, `HeroPattern.tsx`, `GridPattern.tsx`, `SectionProvider.tsx`, `Search.tsx`, `MobileNavigation.tsx`, `Button.tsx`, `ThemeToggle.tsx`.

**Verified no collateral damage:** grep confirmed `Button` and `Heading` are imported only from deleted Protocol pages/layouts. `features/Chat/**` does not import any deleted component.

**Kept:** `components/icons/` (28 custom feature icons), all of `features/Chat/**`.

**Routes (`App.tsx`) trimmed:**

```tsx
<Routes>
  <Route element={<AppShell />}>
    <Route path="/" element={<ChatPage />}>
      <Route path="checkout/:orderIds"         element={<OrderCheckoutPanel />} />
      <Route path="checkout/:orderIds/payment" element={<OrderPaymentPanel />} />
      <Route path="invoice/:invoiceId"         element={<InvoicePanel />} />
    </Route>
    <Route path="/dashboards"  element={<div>Dashboard</div>} />
    <Route path="/staff/*"     element={<div>Staff</div>} />
    <Route path="/customers/*" element={<div>Customers</div>} />
    <Route path="/catalogs/*"  element={<div>Catalogs</div>} />
  </Route>
</Routes>
```

`AppShell = <Providers><AppSidebarLayout sidebar={<AppSidebar/>} navbar={<Logo/>}><Outlet/></AppSidebarLayout></Providers>`. `allSections` record removed.

## 8. `ChatPage` rewrite

File: `app/frontend/pages/ChatPage.tsx`

Three Protocol-era pieces removed from the current implementation:
1. `HeroPattern` — decorative gradient tied to docs aesthetic.
2. `pt-16` + `sticky top-16 h-[calc(90vh-5rem)]` — compensated for the dropped fixed Header.
3. `[html_:where(&>*)]:mx-auto [html_:where(&>*)]:max-w-2xl …` — Protocol-doc container math for MDX children.

`prose dark:prose-invert` wrapper kept — Chat renders AI markdown via `react-markdown`; removing degrades typography.

```tsx
import { Outlet, useOutlet } from "react-router-dom";
import { Chat } from "@/features/Chat";
import { CareAppProvider } from "@/features/Chat/CareAppContext";

function ChatPageContent() {
  const outlet = useOutlet();

  return (
    <article className="flex h-full flex-col">
      <div className="flex flex-auto min-h-0">
        <div className="prose dark:prose-invert mx-auto w-full max-w-3xl flex-auto min-w-0 print:hidden">
          <Chat />
        </div>

        {outlet && (
          <aside className="w-[360px] flex-shrink-0 p-4 sticky top-0 self-start h-[calc(100vh-1rem)] flex flex-col">
            <Outlet />
          </aside>
        )}
      </div>
    </article>
  );
}

export function ChatPage() {
  return (
    <CareAppProvider>
      <ChatPageContent />
    </CareAppProvider>
  );
}
```

## 9. Devise auth views — Slim rewrites (light + dark)

### 9.1 Dark-mode init script

Inline, synchronous, runs in `<head>` before stylesheets so `.dark` is on `<html>` before first paint. Reads the same `localStorage.theme` key that `next-themes` writes (providers.tsx uses the default key).

```javascript
(function () {
  try {
    var t = localStorage.getItem('theme');
    var p = matchMedia('(prefers-color-scheme: dark)').matches;
    if (t === 'dark' || ((!t || t === 'system') && p)) {
      document.documentElement.classList.add('dark');
    }
  } catch (e) {}
})();
```

Embedded via Slim's `javascript:` filter in:
- `app/views/layouts/_base.html.slim` (after `csp_meta_tag`, before `stylesheet_link_tag :app`).
- `app/views/layouts/spa.html.slim` (in `<head>`, before `vite_client_tag`).

### 9.2 Class-string lexicon

Reusable string sets (all Slim templates adopt these inline):

```
# Heading (h2)
text-2xl/8 font-semibold tracking-tight text-zinc-950 dark:text-white

# Field label
text-sm/6 font-medium text-zinc-950 dark:text-white

# Input
block w-full rounded-lg border-0 px-3 py-1.5 text-base/6 sm:text-sm/6 shadow-sm
bg-white text-zinc-950 placeholder:text-zinc-500 ring-1 ring-inset ring-zinc-950/10 hover:ring-zinc-950/20
dark:bg-zinc-800 dark:text-white dark:placeholder:text-zinc-400 dark:ring-white/10 dark:hover:ring-white/20
focus:outline-none focus:ring-2 focus:ring-inset focus:ring-blue-500
disabled:opacity-50

# Primary button
inline-flex w-full items-center justify-center gap-x-2 rounded-lg px-3.5 py-2.5 text-sm/6 font-semibold shadow-sm
bg-zinc-950 text-white hover:bg-zinc-800
dark:bg-white dark:text-zinc-950 dark:hover:bg-zinc-100
focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-blue-500

# Secondary button (OAuth)
inline-flex w-full items-center justify-center gap-x-2 rounded-lg bg-white px-3.5 py-2.5 text-sm/6 font-semibold text-zinc-950 shadow-sm ring-1 ring-zinc-950/10 hover:bg-zinc-50
dark:bg-zinc-800 dark:text-white dark:ring-white/10 dark:hover:bg-zinc-700

# Alert
rounded-lg bg-red-50 p-4 ring-1 ring-red-200 text-sm text-red-700
dark:bg-red-500/10 dark:ring-red-500/20 dark:text-red-300

# Text link
text-sm text-zinc-600 underline decoration-zinc-400 underline-offset-2 hover:text-zinc-950 hover:decoration-zinc-950
dark:text-zinc-400 dark:decoration-zinc-600 dark:hover:text-white dark:hover:decoration-white

# Login card (layouts/login.html.slim)
rounded-2xl bg-white p-8 shadow-lg ring-1 ring-zinc-950/5
dark:bg-zinc-900 dark:ring-white/10

# Login body
bg-zinc-50 text-zinc-950 antialiased dark:bg-zinc-950 dark:text-white
```

### 9.3 Template changes

- **`spa.html.slim`** — add dark-mode init script; body gets `class="h-full bg-zinc-50 dark:bg-zinc-900"`.
- **`layouts/login.html.slim`** — keep gradient-blur shell; body picks up "Login body" string; card picks up "Login card" string.
- **`sessions/new.html.slim`** — already hand-styled, align to lexicon.
- **`passwords/new.html.slim`, `passwords/edit.html.slim`, `registrations/new.html.slim`, `confirmations/new.html.slim`, `unlocks/new.html.slim`** — apply lexicon: heading, `form_for … class: 'mt-8 space-y-6'`, each field wrapped in a `div` with label + input, `f.submit` with primary button class.
- **`accounts/shared/_links.html.slim`** — vertical flex column of text links; OAuth buttons styled with the Secondary button class.
- **`accounts/shared/_error_messages.html.slim`** — wrap as Alert (`rounded-lg bg-red-50 p-4 …`) with `h3 text-sm font-semibold text-red-800` title and `ul list-disc pl-5 text-sm text-red-700 space-y-1` body.

## 10. Chat features migration

Targeted swaps only. Lexical editor internals, animated indicators, and the Lexical autocomplete ghost-text suggestion stay native. This section catalogues what gets swapped.

### 10.1 `CancelOrderModal.jsx` → Catalyst `Dialog`

```jsx
import { useState } from "react"
import { Dialog, DialogTitle, DialogDescription, DialogBody, DialogActions } from "@/components/catalyst/dialog"
import { Field, Label } from "@/components/catalyst/fieldset"
import { Input } from "@/components/catalyst/input"
import { Button } from "@/components/catalyst/button"

export function CancelOrderModal({ order, onConfirm, onDismiss }) {
  const [reason, setReason] = useState("Cancelled at checkout")
  const [input, setInput]   = useState("")
  const matches = input === order.receipt_number

  return (
    <Dialog open onClose={onDismiss} size="sm">
      <DialogTitle>Cancel order?</DialogTitle>
      <DialogDescription>
        Removing the last item will cancel <strong>{order.receipt_number}</strong>. This cannot be undone.
      </DialogDescription>
      <DialogBody className="space-y-4">
        <Field>
          <Label>Reason</Label>
          <Input value={reason} onChange={(e) => setReason(e.target.value)} />
        </Field>
        <Field>
          <Label>Type the receipt number to confirm</Label>
          <Input
            autoFocus
            value={input}
            onChange={(e) => setInput(e.target.value)}
            placeholder={order.receipt_number}
            invalid={input.length > 0 && !matches}
          />
        </Field>
      </DialogBody>
      <DialogActions>
        <Button plain onClick={onDismiss}>Dismiss</Button>
        <Button color="red" disabled={!matches} onClick={() => onConfirm({ reason })}>
          Cancel order
        </Button>
      </DialogActions>
    </Dialog>
  )
}
```

### 10.2 Order / Invoice panels → Catalyst `Button` + `Input`

- `OrderCheckoutPanel/index.jsx` — action-row buttons + any inputs → `Button`, `Input`.
- `OrderCheckoutPanel/LineItem.jsx` — qty input → `Input`.
- `OrderCheckoutPanel/ProductPicker.jsx` — search input → `Input`; item-row buttons → `Button plain`.
- `OrderPaymentPanel/index.jsx`, `OrderPaymentPanel/PaymentStep.jsx` — simple buttons/inputs → Catalyst; vendor-controlled payment fields stay native if present.
- `InvoicePanel/index.jsx` — action buttons + inputs → Catalyst.

### 10.3 `Conversation/DataTable.jsx` → Catalyst `Table`

Plain 60-line table (not virtualized despite folder naming). Straight swap:

```jsx
import { Table, TableHead, TableRow, TableHeader, TableBody, TableCell } from "@/components/catalyst/table"

// inside render:
<Table dense>
  <TableHead>
    <TableRow>
      {columns.map(col => <TableHeader key={col}>{formatHeader(col)}</TableHeader>)}
    </TableRow>
  </TableHead>
  <TableBody>
    {rows.map((row, i) => (
      <TableRow key={i}>
        {columns.map(col => <TableCell key={col}>{formatValue(row[col])}</TableCell>)}
      </TableRow>
    ))}
  </TableBody>
</Table>
```

### 10.4 `Box/SendButton.jsx` → Catalyst `Button` with overrides

Catalyst `Button` is rectangular by default; circular 28px icon button needs className overrides. The `!` prefix forces specificity over Catalyst base classes; if that fails, drop Catalyst's base classes via `clsx` merge order.

```jsx
import { Button } from "@/components/catalyst/button"

<Button
  onClick={handleClick}
  className="!rounded-full !size-7 !p-0 !bg-emerald-500 !text-white hover:!bg-emerald-600 flex items-center justify-center"
>
  <svg viewBox="0 0 20 20" fill="currentColor" className="size-4 rotate-90" aria-hidden>
    <path d="M10.894 2.553a1 1 0 0 0-1.788 0l-7 14a1 1 0 0 0 1.169 1.409l5-1.429A1 1 0 0 0 9 15.571V11a1 1 0 1 1 2 0v4.571a1 1 0 0 0 .725.962l5 1.428a1 1 0 0 0 1.17-1.408l-7-14Z" />
  </svg>
</Button>
```

### 10.5 `Conversation/UserAvatar.jsx` / `AIAvatar.jsx` → Catalyst `Avatar`

Decision deferred to implementation: swap to Catalyst `Avatar` if current implementation is a simple circular image/initials; keep custom if it has animated states. Note in commit message.

### 10.6 Dropups → custom Catalyst `Popover`

Add `components/catalyst/popover.jsx` (project-custom, not upstream) wrapping `@headlessui/react`'s `Popover`:

```jsx
import * as Headless from '@headlessui/react'
import clsx from 'clsx'
import React from 'react'

export const Popover = Headless.Popover
export const PopoverButton = Headless.PopoverButton

export function PopoverPanel({ className, anchor = 'top start', ...props }) {
  return (
    <Headless.PopoverPanel
      transition
      anchor={anchor}
      className={clsx(
        className,
        'isolate min-w-64 rounded-xl p-1 outline outline-transparent focus:outline-hidden',
        'bg-white/95 backdrop-blur-xl dark:bg-zinc-800/95',
        'shadow-lg ring-1 ring-zinc-950/10 dark:ring-white/10',
        'transition data-closed:opacity-0 data-closed:scale-95',
        'data-enter:duration-150 data-enter:ease-out',
        'data-leave:duration-100 data-leave:ease-in',
      )}
      {...props}
    />
  )
}
```

Toolbar refactor (`features/Chat/Box/Toolbar.jsx`): replace three `useState` + three `useEffect` (outside-click handlers) + three `useRef` with three `<Popover>` blocks:

```jsx
<Popover>
  <PopoverButton as={BadgeButton} badge={queued.size} title="Customer queue"
                 disabled={queued_in_progress_customers.size === 0}
                 className="flex size-16 items-center justify-center rounded-xl text-teal-500 dark:text-teal-400 hover:bg-white/30 dark:hover:bg-zinc-700/40 transition">
    <QueueIcon className="size-12" />
  </PopoverButton>
  <PopoverPanel anchor="top start" className="mb-2">
    <QueuedCustomersDropup bookings={queued_in_progress_customers} />
  </PopoverPanel>
</Popover>
```

The Cash Register and Providers buttons follow the same `<Popover><PopoverButton as={BadgeButton}…/><PopoverPanel>…</PopoverPanel></Popover>` pattern. The three dropup components (`ProvidersDropup`, `QueuedCustomersDropup`, `CheckingOutOrdersDropup`) become pure presentational bodies — no own `absolute` positioning, no own ring/shadow/backdrop chrome. The floating chrome lives in `PopoverPanel`.

Prerequisite: `BadgeButton` must adopt `forwardRef` so HeadlessUI can attach its anchor ref.

### 10.7 Explicitly kept native

- `Box/SubmitPlugin.jsx`, `FocusPlugin.jsx`, `AutocompletePlugin.jsx`, `FocusTrackerPlugin.jsx` — Lexical editor plugins.
- `Box/CyclingPlaceholder.jsx`, `ThinkingIndicator.jsx`, `SendingMessage.jsx` — custom animations.
- `Conversation/VirtualRow.jsx`, `index.jsx` — virtualized message-list internals (`@tanstack/react-virtual`); Catalyst has no virtualized list.
- All custom icon SVGs under `Box/*Icon.jsx`.
- Lexical autocomplete ghost-text (`AutocompletePlugin.jsx` inline `<span>` rendering) — not a popover.

## 11. Rollout

Single PR, staged commits for reviewability:

1. `feat(ui): add Catalyst UI kit to components/catalyst/` — includes `tsconfig.json` `allowJs: true` and `.eslintignore` entry for `components/catalyst/**`.
2. `feat(ui): wire Catalyst Link to react-router-dom`
3. `feat(ui): add custom Catalyst Popover primitive`
4. `feat(ui): add AppSidebarLayout + AppSidebar with desktop collapse`
5. `feat(ui): rewire App.tsx and ChatPage onto AppSidebarLayout`
6. `chore(ui): delete Protocol template scaffolding`
7. `style(auth): add dark-mode init script to base + spa layouts`
8. `style(auth): restyle Devise Slim views to Catalyst aesthetic (light + dark)`
9. `refactor(chat): migrate CancelOrderModal + Order/Invoice panels to Catalyst Dialog+Button+Input`
10. `refactor(chat): swap DataTable to Catalyst Table`
11. `refactor(chat): swap SendButton to Catalyst Button with circular overrides`
12. `refactor(chat): migrate Toolbar dropups to Catalyst Popover`
13. `test: update Chat feature tests + remove dead specs`
14. `chore: run linters`

## 12. Verification

Automated:
```sh
npm run lint          # ESLint + prettier + stylelint
npm test              # Jest (after removing dead tests)
with-rvm bin/rake     # erb_lint + rubocop + rspec
```

Manual (browser, with GIF capture for each):

1. `bin/dev` up.
2. Desktop `/` — Chat renders, sidebar fixed at 256px, no top header bar.
3. Click collapse toggle — sidebar shrinks to 64px, labels hide, icons centered, main content slides left.
4. Reload — collapsed state persists via `localStorage.careconnect.sidebar.collapsed`.
5. `/dashboards`, `/staff`, `/customers`, `/catalogs` — placeholders render inside sidebar layout.
6. Mobile viewport (< lg) — hamburger opens slide-over sidebar; no collapse control on mobile.
7. Dark mode — open Account dropdown → Theme → Dark; all Catalyst `dark:` classes apply. Reload; theme sticks.
8. Nested Chat panels — visit `/checkout/:orderIds`, `/checkout/:orderIds/payment`, `/invoice/:invoiceId`; right panel renders.
9. Sign out → `/accounts/sign_in` renders Catalyst-styled form; sign in; return to `/`.
10. `/accounts/password/new`, `/accounts/password/edit?reset_password_token=…`, `/accounts/sign_up` (if enabled), `/accounts/confirmation/new`, `/accounts/unlock/new` — verify styling light + dark.
11. No-FOUC check: hard-reload `/` and `/accounts/sign_in` in DevTools "Slow 3G" — neither flashes light before dark (or vice versa).
12. Trigger `CancelOrderModal` via checkout flow; verify role="dialog", Esc closes, backdrop click closes, red confirm disables until receipt matches.
13. Click Toolbar Queue button → popover opens above button; click button again → closes; click elsewhere → closes; Esc → closes. Repeat for Cash Register and Providers.
14. Send a chat message; SendButton stays circular, emerald, hover-darkens; no layout shift.
15. Trigger an AI tool-result with tabular data; DataTable renders with Catalyst styling.

## 13. Risks

| Risk | Mitigation |
|---|---|
| `motion/react` import in `sidebar.jsx` may not resolve | `motion` v12 exposes `motion/react`. Verify at `bin/dev` boot; fallback is `framer-motion/react`. |
| Bookmarks to `/webhooks`, `/contacts`, etc. return 404 | Accept — those were Protocol scaffolding, not production routes. |
| Catalyst `Dialog` mounts via portal — existing modal tests query scoped containers | Switch to `screen.getBy*` (queries document body). |
| Catalyst `Avatar` doesn't support animated "thinking" variant | If AIAvatar has animation, keep native; document in commit. |
| Dark-mode script conflicts with next-themes on re-hydrate | Script and next-themes read the same `localStorage.theme` key and same logic — they agree. Verified by design. |
| `javascript:` Slim filter availability | `gem 'slim-rails'` ships with the filter; verify once. Fallback: `= raw("<script>…</script>")`. |
| Chat test class-name assertions break | Migrate assertions to role/text/label queries (project's preferred RTL pattern). |
| HeadlessUI `Popover` anchor positioning differs from hand-rolled `absolute bottom-full left-0` | `anchor="top start"` + `className="mb-2"` on `PopoverPanel`; tune visually once. |
| `PopoverButton as={BadgeButton}` requires forwarded ref | Convert `BadgeButton` to `forwardRef`. |
| Existing dropup tests render without `Popover` context | Wrap test render in a helper that mounts `<Popover defaultOpen>…</Popover>`. |
| Tailwind v4 CSS anchor positioning compat | HeadlessUI `Popover` anchor prop uses JS (floating-ui), not CSS anchor. No Tailwind concern. |
| Catalyst Button `!rounded-full` override insufficient for JIT | Fallback: full className override merged via clsx — Catalyst base classes get overridden by later entries. |
| Catalyst `.jsx` in `.tsx` codebase — TS strict mode complaints | `allowJs: true` + `noImplicitAny: false` for `.jsx`. Catalyst files are vendored. |
| Collapsed-state flash on first paint | `useState(() => localStorage.getItem(KEY) === "true")` synchronous initializer. |

## 14. Not in scope (explicit follow-ups)

- Wiring `WorkspaceDropdown` / `AccountDropdown` to real tenant + account data hooks.
- Populating `/dashboards`, `/staff`, `/customers`, `/catalogs` with real pages.
- Migrating `Conversation/index.jsx` message-list rendering to Catalyst primitives (performance-sensitive; custom layout).
