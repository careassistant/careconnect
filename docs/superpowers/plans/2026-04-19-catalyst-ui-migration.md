# Catalyst UI Migration — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Migrate the Care Connect React SPA and Devise Slim auth views from the Tailwind Protocol template to the Tailwind Catalyst UI kit, standardized on a collapsible `SidebarLayout` with full dark-mode support.

**Architecture:** Single PR on branch `catalyst-ui-kit`, 14 staged commits. Catalyst `.jsx` dropped in as-shipped under `app/frontend/components/catalyst/`; a custom `AppSidebarLayout` extends Catalyst's `SidebarLayout` with desktop collapse; a custom `Popover` primitive is added alongside upstream; Protocol docs-site scaffolding deleted wholesale; Devise Slim views restyled inline with Catalyst class strings; targeted `features/Chat/**` primitives swapped to Catalyst components.

**Tech Stack:** React 19, react-router-dom 7, Tailwind CSS 4 (`@tailwindcss/vite`), HeadlessUI (`@headlessui/react` ^2.2.10), `motion` 12, `clsx`, `@heroicons/react` 2, `next-themes` 0.4, Jest 30, React Testing Library 16. Rails 7 + Slim + Devise for auth views.

**Design doc:** `docs/superpowers/specs/2026-04-18-catalyst-ui-migration-design.md` — this plan follows the spec's commit ordering in §11 verbatim.

---

## Preconditions

- On branch `catalyst-ui-kit`, working tree clean except for untracked `docs/catalyst-ui-kit/` (the Catalyst ZIP extract).
- `with-rvm` is available; Ruby commands must be prefixed with it.
- Dev server (`bin/dev`) starts cleanly on master before beginning.

Sanity check before starting:

```sh
git status
with-rvm bundle exec rspec --dry-run 2>&1 | head -5     # spec loader works
npm test -- --listTests 2>&1 | tail -5                   # jest loader works
```

If any of these fail, diagnose before continuing.

---

## File Structure

### Created

```
app/frontend/components/catalyst/
├── alert.jsx, auth-layout.jsx, avatar.jsx, badge.jsx, button.jsx,
├── checkbox.jsx, combobox.jsx, description-list.jsx, dialog.jsx,
├── divider.jsx, dropdown.jsx, fieldset.jsx, heading.jsx, input.jsx,
├── listbox.jsx, navbar.jsx, pagination.jsx, radio.jsx, select.jsx,
├── sidebar-layout.jsx, sidebar.jsx, stacked-layout.jsx, switch.jsx,
├── table.jsx, text.jsx, textarea.jsx                     (25 pristine upstream)
├── link.jsx                                               (1 upstream, replaced body)
├── popover.jsx                                            (1 project-custom)
└── README.md                                              (provenance notes)

app/frontend/layouts/
├── AppSidebarLayout.tsx
└── AppSidebar.tsx
```

### Modified

```
app/frontend/
├── App.tsx                                        (trim routes, single layout)
└── pages/ChatPage.tsx                             (drop Protocol scaffolding)

app/frontend/features/Chat/
├── Box/Toolbar.jsx                                (Popover-ize dropups)
├── Box/SendButton.jsx                             (Catalyst Button)
├── Box/ProvidersDropup.jsx                        (strip chrome)
├── Box/QueuedCustomersDropup.jsx                  (strip chrome)
├── Box/CheckingOutOrdersDropup.jsx                (strip chrome)
├── Conversation/DataTable.jsx                     (Catalyst Table)
├── OrderCheckoutPanel/CancelOrderModal.jsx        (Catalyst Dialog)
├── OrderCheckoutPanel/index.jsx                   (Catalyst Button/Input)
├── OrderCheckoutPanel/LineItem.jsx                (Catalyst Input)
├── OrderCheckoutPanel/ProductPicker.jsx           (Catalyst Input/Button)
├── OrderPaymentPanel/index.jsx                    (Catalyst primitives)
├── OrderPaymentPanel/PaymentStep.jsx              (Catalyst primitives)
└── InvoicePanel/index.jsx                         (Catalyst primitives)

app/views/
├── layouts/spa.html.slim                          (dark-mode script + bg)
├── layouts/_base.html.slim                        (dark-mode script)
├── layouts/login.html.slim                        (card chrome + dark)
└── accounts/
    ├── sessions/new.html.slim
    ├── passwords/new.html.slim
    ├── passwords/edit.html.slim
    ├── registrations/new.html.slim
    ├── confirmations/new.html.slim
    ├── unlocks/new.html.slim
    └── shared/
        ├── _links.html.slim
        └── _error_messages.html.slim

eslint.config.js                                   (ignore Catalyst dir)
```

### Deleted

```
app/frontend/layouts/
├── ChatLayout.tsx, DefaultLayout.tsx, Header.tsx,
├── Footer.tsx, Navigation.tsx, AppNavigation.tsx

app/frontend/pages/
├── QuickstartPage.tsx, SdksPage.tsx, AuthenticationPage.tsx,
├── PaginationPage.tsx, ErrorsPage.tsx, WebhooksPage.tsx,
├── ContactsPage.tsx, ConversationsPage.tsx, MessagesPage.tsx,
├── GroupsPage.tsx, AttachmentsPage.tsx, HomePage.tsx

app/frontend/components/
├── Heading.tsx, Prose.tsx, Code.tsx, Tag.tsx, Resources.tsx,
├── Guides.tsx, Feedback.tsx, mdx.tsx, HeroPattern.tsx,
├── GridPattern.tsx, SectionProvider.tsx, Search.tsx,
├── MobileNavigation.tsx, Button.tsx, ThemeToggle.tsx
```

Total: 28 files created, ~21 files modified, 33 files deleted.

---

## Task 1: Add Catalyst UI kit to components/catalyst/

**Spec reference:** §3.1, commit #1.

**Files:**
- Create: `app/frontend/components/catalyst/alert.jsx` (+ 26 sibling `.jsx` files copied from `docs/catalyst-ui-kit/javascript/`)
- Create: `app/frontend/components/catalyst/README.md`
- Modify: `eslint.config.js`

- [ ] **Step 1: Create the destination directory**

```sh
mkdir -p /Users/qen/Projects/recursiveloop/care_connect/app/frontend/components/catalyst
```

- [ ] **Step 2: Copy all 27 Catalyst `.jsx` files as-shipped**

```sh
cp /Users/qen/Projects/recursiveloop/care_connect/docs/catalyst-ui-kit/javascript/*.jsx \
   /Users/qen/Projects/recursiveloop/care_connect/app/frontend/components/catalyst/
ls /Users/qen/Projects/recursiveloop/care_connect/app/frontend/components/catalyst | wc -l
```

Expected output: `27`

- [ ] **Step 3: Write provenance README**

Create `app/frontend/components/catalyst/README.md`:

```markdown
# Catalyst UI Kit

This directory contains the Tailwind Catalyst UI kit (v1, JavaScript variant).

## Provenance

Most files in this directory are vendored **as-shipped** from Tailwind Catalyst
and kept unmodified so we can diff and apply upstream updates cleanly. Do not
restyle or refactor these files without a strong reason.

### Upstream files (pristine)

alert.jsx, auth-layout.jsx, avatar.jsx, badge.jsx, button.jsx, checkbox.jsx,
combobox.jsx, description-list.jsx, dialog.jsx, divider.jsx, dropdown.jsx,
fieldset.jsx, heading.jsx, input.jsx, listbox.jsx, navbar.jsx, pagination.jsx,
radio.jsx, select.jsx, sidebar-layout.jsx, sidebar.jsx, stacked-layout.jsx,
switch.jsx, table.jsx, text.jsx, textarea.jsx

### Upstream files (adapted — do not blindly overwrite)

- `link.jsx` — rewritten to wrap `react-router-dom`'s `<Link>` so in-app
  navigation stays client-side. See comment at top of file.

### Project-custom additions (not upstream)

- `popover.jsx` — wraps `@headlessui/react`'s `<Popover>` with Catalyst-style
  floating-card chrome. Catalyst does not ship a Popover primitive; we added
  this one for the Chat `Box/Toolbar.jsx` dropups. Keep styling in sync with
  the rest of Catalyst when the kit is updated.

## Updating

Download the latest Catalyst ZIP, extract `javascript/` into
`docs/catalyst-ui-kit/`, then diff against this directory:

    diff -u docs/catalyst-ui-kit/javascript/ app/frontend/components/catalyst/

Apply upstream changes to pristine files. For adapted (`link.jsx`) or custom
(`popover.jsx`) files, review the upstream diff by hand.
```

- [ ] **Step 4: Ignore Catalyst dir in ESLint**

Edit `eslint.config.js`. Replace the file contents with:

```js
/** @type {import("@types/eslint").Linter.Config */

import globals from "globals";
import js from "@eslint/js";
import eslintPluginPrettierRecommended from "eslint-plugin-prettier/recommended";
import tseslint from "typescript-eslint";

export default tseslint.config(
  {
    ignores: ["app/frontend/components/catalyst/**/*"],
  },
  js.configs.recommended,
  ...tseslint.configs.recommended,
  eslintPluginPrettierRecommended,
  {
    files: ["**/*.{js,jsx,ts,tsx}"],
    languageOptions: {
      ecmaVersion: 2022,
      sourceType: "module",
      globals: {
        ...globals.browser,
        ...globals.es2021,
      },
    },
    rules: {
      "no-unused-vars": "off",
      "@typescript-eslint/no-unused-vars": [
        "error",
        {
          args: "after-used",
          argsIgnorePattern: "^_",
          varsIgnorePattern: "^_",
        },
      ],
      "no-var": "error",
      "prettier/prettier": "error",
    },
  },
);
```

- [ ] **Step 5: Confirm `tsconfig.json` already supports `.jsx`**

```sh
grep '"allowJs"' /Users/qen/Projects/recursiveloop/care_connect/tsconfig.json
```

Expected output: `"allowJs": true,`

If it's missing, add it inside `compilerOptions`. (It is already set today; this step only guards against drift.)

- [ ] **Step 6: Smoke-test — ESLint does not scan Catalyst, Vite boots**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect && npm run lint:js 2>&1 | tail -20
```

Expected: no errors for `components/catalyst/**` paths. Any existing lint errors on other files are pre-existing.

```sh
cd /Users/qen/Projects/recursiveloop/care_connect && timeout 8 bin/dev 2>&1 | tail -10 || true
```

Expected: Vite starts; no import resolution errors from catalyst files. It's OK to kill with Ctrl-C or rely on `timeout`.

- [ ] **Step 7: Commit**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect
git add app/frontend/components/catalyst eslint.config.js
git commit -m "$(cat <<'EOF'
feat(ui): add Catalyst UI kit to components/catalyst/

Vendor the Tailwind Catalyst JavaScript kit (27 .jsx files) as-shipped
under app/frontend/components/catalyst/. Ignore the directory in ESLint
so upstream files stay diffable against future Catalyst releases.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 2: Wire Catalyst `Link` to react-router-dom

**Spec reference:** §6, commit #2.

**Files:**
- Modify: `app/frontend/components/catalyst/link.jsx`

- [ ] **Step 1: Replace `components/catalyst/link.jsx` wholesale**

The file currently has a TODO stub that renders a plain `<a>`. Replace its full contents with:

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

- [ ] **Step 2: Sanity check**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect && timeout 8 bin/dev 2>&1 | tail -10 || true
```

Expected: no module-resolution errors. No consumers of the adapted `Link` exist yet (Catalyst primitives are imported starting in Task 4), so this is a structural-only check.

- [ ] **Step 3: Commit**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect
git add app/frontend/components/catalyst/link.jsx
git commit -m "$(cat <<'EOF'
feat(ui): wire Catalyst Link to react-router-dom

Replace Catalyst's upstream TODO-stub Link component with a forwardRef
wrapper around react-router-dom's Link. External URLs (http, mailto,
tel) fall back to a plain <a>. Headless.DataInteractive is preserved
so Catalyst hover/active states still propagate to dropdown/sidebar items.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 3: Add custom Catalyst `Popover` primitive

**Spec reference:** §10.6, commit #3.

**Files:**
- Create: `app/frontend/components/catalyst/popover.jsx`
- Modify: `app/frontend/components/catalyst/README.md` (already describes `popover.jsx` from Task 1 — no edit needed, just confirm)

- [ ] **Step 1: Create `popover.jsx`**

Write `app/frontend/components/catalyst/popover.jsx` with:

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
        // base: floating card
        'isolate min-w-64 rounded-xl p-1 outline outline-transparent focus:outline-hidden',
        // background
        'bg-white/95 backdrop-blur-xl',
        'dark:bg-zinc-800/95',
        // ring + shadow
        'shadow-lg ring-1 ring-zinc-950/10',
        'dark:ring-white/10',
        // transitions
        'transition data-closed:opacity-0 data-closed:scale-95 data-enter:duration-150 data-enter:ease-out data-leave:duration-100 data-leave:ease-in',
      )}
      {...props}
    />
  )
}
```

- [ ] **Step 2: Confirm the README already documents `popover.jsx`**

```sh
grep -n 'popover.jsx' /Users/qen/Projects/recursiveloop/care_connect/app/frontend/components/catalyst/README.md
```

Expected: line numbers showing the provenance entry from Task 1 Step 3. If it's missing, re-apply the Task 1 README content.

- [ ] **Step 3: Smoke test**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect && timeout 8 bin/dev 2>&1 | tail -10 || true
```

Expected: no module resolution errors.

- [ ] **Step 4: Commit**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect
git add app/frontend/components/catalyst/popover.jsx
git commit -m "$(cat <<'EOF'
feat(ui): add custom Catalyst Popover primitive

Catalyst does not ship a Popover component. Add a thin wrapper around
HeadlessUI's Popover/PopoverButton/PopoverPanel, styled to match the
rest of the kit (rounded-xl, bg-white/dark:bg-zinc-800, ring + shadow,
enter/leave transitions). Used by features/Chat/Box/Toolbar.jsx to
replace hand-rolled outside-click-managed dropups.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 4: Add `AppSidebarLayout` + `AppSidebar`

**Spec reference:** §4, §5, commit #4.

**Files:**
- Create: `app/frontend/layouts/AppSidebarLayout.tsx`
- Create: `app/frontend/layouts/AppSidebar.tsx`

- [ ] **Step 1: Create `AppSidebarLayout.tsx`**

Write `app/frontend/layouts/AppSidebarLayout.tsx`:

```tsx
import * as Headless from "@headlessui/react";
import clsx from "clsx";
import React, { createContext, useContext, useEffect, useState } from "react";
import { NavbarItem } from "@/components/catalyst/navbar";

const STORAGE_KEY = "careconnect.sidebar.collapsed";

type SidebarCollapseValue = {
  collapsed: boolean;
  toggle: () => void;
};

const SidebarCollapseContext = createContext<SidebarCollapseValue>({
  collapsed: false,
  toggle: () => {},
});

export function useSidebarCollapse(): SidebarCollapseValue {
  return useContext(SidebarCollapseContext);
}

function OpenMenuIcon() {
  return (
    <svg data-slot="icon" viewBox="0 0 20 20" aria-hidden="true">
      <path d="M2 6.75C2 6.33579 2.33579 6 2.75 6H17.25C17.6642 6 18 6.33579 18 6.75C18 7.16421 17.6642 7.5 17.25 7.5H2.75C2.33579 7.5 2 7.16421 2 6.75ZM2 13.25C2 12.8358 2.33579 12.5 2.75 12.5H17.25C17.6642 12.5 18 12.8358 18 13.25C18 13.6642 17.6642 14 17.25 14H2.75C2.33579 14 2 13.6642 2 13.25Z" />
    </svg>
  );
}

function CloseMenuIcon() {
  return (
    <svg data-slot="icon" viewBox="0 0 20 20" aria-hidden="true">
      <path d="M6.28 5.22a.75.75 0 0 0-1.06 1.06L8.94 10l-3.72 3.72a.75.75 0 1 0 1.06 1.06L10 11.06l3.72 3.72a.75.75 0 1 0 1.06-1.06L11.06 10l3.72-3.72a.75.75 0 0 0-1.06-1.06L10 8.94 6.28 5.22Z" />
    </svg>
  );
}

function MobileSidebar({
  open,
  close,
  children,
}: {
  open: boolean;
  close: () => void;
  children: React.ReactNode;
}) {
  return (
    <Headless.Dialog open={open} onClose={close} className="lg:hidden">
      <Headless.DialogBackdrop
        transition
        className="fixed inset-0 bg-black/30 transition data-closed:opacity-0 data-enter:duration-300 data-enter:ease-out data-leave:duration-200 data-leave:ease-in"
      />
      <Headless.DialogPanel
        transition
        className="fixed inset-y-0 w-full max-w-80 p-2 transition duration-300 ease-in-out data-closed:-translate-x-full"
      >
        <div className="flex h-full flex-col rounded-lg bg-white shadow-xs ring-1 ring-zinc-950/5 dark:bg-zinc-900 dark:ring-white/10">
          <div className="-mb-3 px-4 pt-3">
            <Headless.CloseButton as={NavbarItem} aria-label="Close navigation">
              <CloseMenuIcon />
            </Headless.CloseButton>
          </div>
          {children}
        </div>
      </Headless.DialogPanel>
    </Headless.Dialog>
  );
}

export function AppSidebarLayout({
  navbar,
  sidebar,
  children,
}: {
  navbar: React.ReactNode;
  sidebar: React.ReactNode;
  children: React.ReactNode;
}) {
  const [collapsed, setCollapsed] = useState<boolean>(() => {
    if (typeof window === "undefined") return false;
    try {
      return window.localStorage.getItem(STORAGE_KEY) === "true";
    } catch {
      return false;
    }
  });

  const [showMobileSidebar, setShowMobileSidebar] = useState(false);

  useEffect(() => {
    try {
      window.localStorage.setItem(STORAGE_KEY, String(collapsed));
    } catch {
      // ignore — private-mode or disabled storage
    }
  }, [collapsed]);

  const toggle = () => setCollapsed((c) => !c);

  return (
    <SidebarCollapseContext.Provider value={{ collapsed, toggle }}>
      <div className="relative isolate flex min-h-svh w-full bg-white max-lg:flex-col lg:bg-zinc-100 dark:bg-zinc-900 dark:lg:bg-zinc-950">
        <div
          className={clsx(
            "fixed inset-y-0 left-0 max-lg:hidden transition-[width] duration-200",
            collapsed ? "w-16" : "w-64",
          )}
        >
          {sidebar}
        </div>

        <MobileSidebar
          open={showMobileSidebar}
          close={() => setShowMobileSidebar(false)}
        >
          {sidebar}
        </MobileSidebar>

        <header className="flex items-center px-4 lg:hidden">
          <div className="py-2.5">
            <NavbarItem
              onClick={() => setShowMobileSidebar(true)}
              aria-label="Open navigation"
            >
              <OpenMenuIcon />
            </NavbarItem>
          </div>
          <div className="min-w-0 flex-1">{navbar}</div>
        </header>

        <main
          className={clsx(
            "flex flex-1 flex-col pb-2 lg:min-w-0 lg:pt-2 lg:pr-2 transition-[padding] duration-200",
            collapsed ? "lg:pl-16" : "lg:pl-64",
          )}
        >
          <div className="grow p-6 lg:rounded-lg lg:bg-white lg:p-10 lg:shadow-xs lg:ring-1 lg:ring-zinc-950/5 dark:lg:bg-zinc-900 dark:lg:ring-white/10">
            {children}
          </div>
        </main>
      </div>
    </SidebarCollapseContext.Provider>
  );
}
```

- [ ] **Step 2: Create `AppSidebar.tsx`**

Write `app/frontend/layouts/AppSidebar.tsx`:

```tsx
import {
  ArrowLeftEndOnRectangleIcon,
  ArrowRightEndOnRectangleIcon,
  ChartBarSquareIcon,
  ChatBubbleLeftRightIcon,
  Cog6ToothIcon,
  MoonIcon,
  SunIcon,
  SwatchIcon,
  UserCircleIcon,
  UsersIcon,
} from "@heroicons/react/20/solid";
import { useTheme } from "next-themes";
import React from "react";
import { useLocation } from "react-router-dom";

import { Avatar } from "@/components/catalyst/avatar";
import {
  Dropdown,
  DropdownButton,
  DropdownDivider,
  DropdownItem,
  DropdownLabel,
  DropdownMenu,
} from "@/components/catalyst/dropdown";
import {
  Sidebar,
  SidebarBody,
  SidebarFooter,
  SidebarHeader,
  SidebarHeading,
  SidebarItem,
  SidebarLabel,
  SidebarSection,
} from "@/components/catalyst/sidebar";
import { useSidebarCollapse } from "@/layouts/AppSidebarLayout";

type NavItem = {
  title: string;
  href: string;
  icon: React.ComponentType<{ className?: string; "data-slot"?: string }>;
};

const NAV_ITEMS: NavItem[] = [
  { title: "Assistant", href: "/", icon: ChatBubbleLeftRightIcon },
  { title: "Dashboard", href: "/dashboards", icon: ChartBarSquareIcon },
  { title: "Staff", href: "/staff", icon: UserCircleIcon },
  { title: "Customers", href: "/customers", icon: UsersIcon },
  { title: "Catalogs", href: "/catalogs", icon: SwatchIcon },
];

function isActive(pathname: string, href: string): boolean {
  if (href === "/") return pathname === "/";
  return pathname.startsWith(href);
}

function WorkspaceDropdown({ collapsed }: { collapsed: boolean }) {
  return (
    <Dropdown>
      <DropdownButton as={SidebarItem} className="lg:mb-2">
        <Avatar src="/icon.png" initials="CC" square />
        {!collapsed && (
          <>
            <SidebarLabel>Care Connect</SidebarLabel>
            <svg viewBox="0 0 20 20" fill="currentColor" data-slot="icon" aria-hidden="true">
              <path d="M5 8l5-5 5 5M5 12l5 5 5-5" stroke="currentColor" strokeWidth="1.5" fill="none" />
            </svg>
          </>
        )}
      </DropdownButton>
      <DropdownMenu className="min-w-64" anchor="bottom start">
        <DropdownItem href="#">
          <Cog6ToothIcon />
          <DropdownLabel>Organization settings</DropdownLabel>
        </DropdownItem>
        <DropdownDivider />
        <DropdownItem disabled>
          <DropdownLabel>Switch organization</DropdownLabel>
        </DropdownItem>
      </DropdownMenu>
    </Dropdown>
  );
}

function AccountDropdown({ collapsed }: { collapsed: boolean }) {
  const { setTheme, theme } = useTheme();
  return (
    <Dropdown>
      <DropdownButton as={SidebarItem}>
        <Avatar initials="•" square />
        {!collapsed && (
          <>
            <SidebarLabel>Account</SidebarLabel>
            <svg viewBox="0 0 20 20" fill="currentColor" data-slot="icon" aria-hidden="true">
              <path d="M5 8l5-5 5 5M5 12l5 5 5-5" stroke="currentColor" strokeWidth="1.5" fill="none" />
            </svg>
          </>
        )}
      </DropdownButton>
      <DropdownMenu className="min-w-56" anchor="top start">
        <DropdownItem href="#">
          <UserCircleIcon />
          <DropdownLabel>My profile</DropdownLabel>
        </DropdownItem>
        <DropdownItem href="#">
          <Cog6ToothIcon />
          <DropdownLabel>Settings</DropdownLabel>
        </DropdownItem>
        <DropdownDivider />
        <SidebarHeading>Theme</SidebarHeading>
        <DropdownItem onClick={() => setTheme("light")}>
          <SunIcon />
          <DropdownLabel>Light{theme === "light" ? " ✓" : ""}</DropdownLabel>
        </DropdownItem>
        <DropdownItem onClick={() => setTheme("dark")}>
          <MoonIcon />
          <DropdownLabel>Dark{theme === "dark" ? " ✓" : ""}</DropdownLabel>
        </DropdownItem>
        <DropdownItem onClick={() => setTheme("system")}>
          <DropdownLabel>System{theme === "system" ? " ✓" : ""}</DropdownLabel>
        </DropdownItem>
        <DropdownDivider />
        <DropdownItem href="/accounts/sign_out" data-method="delete">
          <DropdownLabel>Sign out</DropdownLabel>
        </DropdownItem>
      </DropdownMenu>
    </Dropdown>
  );
}

function CollapseToggle({
  collapsed,
  onClick,
}: {
  collapsed: boolean;
  onClick: () => void;
}) {
  const Icon = collapsed
    ? ArrowRightEndOnRectangleIcon
    : ArrowLeftEndOnRectangleIcon;
  return (
    <div className="mt-1 flex justify-end">
      <button
        type="button"
        onClick={onClick}
        title={collapsed ? "Expand sidebar" : "Collapse sidebar"}
        aria-label={collapsed ? "Expand sidebar" : "Collapse sidebar"}
        className="rounded-lg p-2 text-zinc-400 transition hover:bg-zinc-100 hover:text-zinc-900 dark:hover:bg-white/5 dark:hover:text-white"
      >
        <Icon className="size-5" />
      </button>
    </div>
  );
}

export function AppSidebar() {
  const { collapsed, toggle } = useSidebarCollapse();
  const { pathname } = useLocation();

  return (
    <Sidebar>
      <SidebarHeader>
        <WorkspaceDropdown collapsed={collapsed} />
      </SidebarHeader>

      <SidebarBody>
        <SidebarSection>
          {NAV_ITEMS.map(({ href, title, icon: Icon }) => (
            <SidebarItem
              key={href}
              href={href}
              current={isActive(pathname, href)}
              title={collapsed ? title : undefined}
              aria-label={collapsed ? title : undefined}
            >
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
  );
}
```

- [ ] **Step 3: Smoke test (no consumer yet)**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect && timeout 8 bin/dev 2>&1 | tail -10 || true
```

Expected: no module resolution errors. `App.tsx` still mounts the old layouts — this is fine; the new layout files are not yet imported.

- [ ] **Step 4: Commit**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect
git add app/frontend/layouts/AppSidebarLayout.tsx app/frontend/layouts/AppSidebar.tsx
git commit -m "$(cat <<'EOF'
feat(ui): add AppSidebarLayout + AppSidebar with desktop collapse

AppSidebarLayout mirrors Catalyst's SidebarLayout structure with two
extensions: (1) desktop sidebar width toggles between w-64 (expanded)
and w-16 (collapsed) via useState persisted to localStorage; (2)
content wrapper drops Catalyst's mx-auto max-w-6xl so pages choose
their own width. Mobile slide-over behavior unchanged.

AppSidebar composes SidebarHeader (workspace dropdown, placeholder
data), SidebarBody (5 nav items), SidebarFooter (account dropdown with
theme submenu + collapse toggle). No consumers yet — App.tsx is
rewired in the next commit.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 5: Rewire `App.tsx` and rewrite `ChatPage.tsx`

**Spec reference:** §7, §8, commit #5.

**Files:**
- Modify: `app/frontend/App.tsx`
- Modify: `app/frontend/pages/ChatPage.tsx`

- [ ] **Step 1: Rewrite `App.tsx` wholesale**

Replace the full contents of `app/frontend/App.tsx` with:

```tsx
import { Outlet, Route, Routes } from "react-router-dom";

import { AppSidebarLayout } from "@/layouts/AppSidebarLayout";
import { AppSidebar } from "@/layouts/AppSidebar";
import { Logo } from "@/layouts/Logo";
import { Providers } from "@/providers";

import { ChatPage } from "@/pages/ChatPage";
import { OrderPaymentPanel } from "@/features/Chat/OrderPaymentPanel";
import { InvoicePanel } from "@/features/Chat/InvoicePanel";
import { OrderCheckoutPanel } from "@/features/Chat/OrderCheckoutPanel";

function AppShell() {
  return (
    <Providers>
      <AppSidebarLayout sidebar={<AppSidebar />} navbar={<Logo className="h-6" />}>
        <Outlet />
      </AppSidebarLayout>
    </Providers>
  );
}

export default function App() {
  return (
    <Routes>
      <Route element={<AppShell />}>
        <Route path="/" element={<ChatPage />}>
          <Route path="checkout/:orderIds" element={<OrderCheckoutPanel />} />
          <Route path="checkout/:orderIds/payment" element={<OrderPaymentPanel />} />
          <Route path="invoice/:invoiceId" element={<InvoicePanel />} />
        </Route>
        <Route path="/dashboards" element={<div>Dashboard</div>} />
        <Route path="/staff/*" element={<div>Staff</div>} />
        <Route path="/customers/*" element={<div>Customers</div>} />
        <Route path="/catalogs/*" element={<div>Catalogs</div>} />
      </Route>
    </Routes>
  );
}
```

- [ ] **Step 2: Rewrite `pages/ChatPage.tsx` wholesale**

Replace the full contents of `app/frontend/pages/ChatPage.tsx` with:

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

- [ ] **Step 3: Smoke-test in the browser**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect && bin/dev
```

Open `http://localhost:3000/` in the browser. Verify:

1. Sidebar renders on the left with Assistant/Dashboard/Staff/Customers/Catalogs items.
2. The Chat feature renders in the main content area.
3. Clicking the sidebar collapse toggle (bottom-right of sidebar) shrinks it to 64px; labels disappear; icons remain.
4. Reload — collapsed state persists.
5. Navigate to `/dashboards`, `/staff`, `/customers`, `/catalogs` — each renders its placeholder text inside the sidebar layout.
6. Mobile viewport (DevTools < lg breakpoint, e.g., 900px wide) — hamburger icon appears; clicking opens a slide-over sidebar.

Stop `bin/dev` with Ctrl-C when done.

- [ ] **Step 4: Commit**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect
git add app/frontend/App.tsx app/frontend/pages/ChatPage.tsx
git commit -m "$(cat <<'EOF'
feat(ui): rewire App.tsx and ChatPage onto AppSidebarLayout

Replace the two-layout structure (ChatLayout/DefaultLayout) with a
single AppSidebarLayout wrapping Providers + AppSidebar. Routes
trimmed to the five real app paths (/ with nested checkout/invoice
panels, /dashboards, /staff, /customers, /catalogs). Protocol docs
routes and their allSections metadata are removed.

ChatPage drops HeroPattern, the pt-16 header offset, and the
Protocol-era [html_:where(&>*)] container math. prose wrapping kept
for AI-markdown typography. Side-panel outlet pattern preserved.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 6: Delete Protocol template scaffolding

**Spec reference:** §7, commit #6.

**Files:**
- Delete: 33 files (6 layouts, 12 pages, 15 components).

- [ ] **Step 1: Confirm no live consumer imports any deleted file**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect
grep -rE "@/(layouts/(ChatLayout|DefaultLayout|Header|Footer|Navigation|AppNavigation))" \
     app/frontend --include='*.tsx' --include='*.ts' --include='*.jsx' --include='*.js' \
     --exclude-dir=__tests__
```

Expected: no output (all references are inside files that will themselves be deleted or inside `App.tsx`, which was rewritten in Task 5 and no longer imports them).

```sh
grep -rE "@/(pages/(Quickstart|Sdks|Authentication|Pagination|Errors|Webhooks|Contacts|Conversations|Messages|Groups|Attachments|Home)Page)" \
     app/frontend --include='*.tsx' --include='*.ts' --include='*.jsx' --include='*.js' \
     --exclude-dir=__tests__
```

Expected: no output.

```sh
grep -rE "@/(components/(Heading|Prose|Code|Tag|Resources|Guides|Feedback|mdx|HeroPattern|GridPattern|SectionProvider|Search|MobileNavigation|Button|ThemeToggle))" \
     app/frontend --include='*.tsx' --include='*.ts' --include='*.jsx' --include='*.js' \
     --exclude-dir=__tests__
```

Expected: no output. If any line comes back, investigate that file — do not delete until it's resolved.

- [ ] **Step 2: Delete 6 layout files**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect
rm app/frontend/layouts/ChatLayout.tsx \
   app/frontend/layouts/DefaultLayout.tsx \
   app/frontend/layouts/Header.tsx \
   app/frontend/layouts/Footer.tsx \
   app/frontend/layouts/Navigation.tsx \
   app/frontend/layouts/AppNavigation.tsx
```

- [ ] **Step 3: Delete 12 page files**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect
rm app/frontend/pages/QuickstartPage.tsx \
   app/frontend/pages/SdksPage.tsx \
   app/frontend/pages/AuthenticationPage.tsx \
   app/frontend/pages/PaginationPage.tsx \
   app/frontend/pages/ErrorsPage.tsx \
   app/frontend/pages/WebhooksPage.tsx \
   app/frontend/pages/ContactsPage.tsx \
   app/frontend/pages/ConversationsPage.tsx \
   app/frontend/pages/MessagesPage.tsx \
   app/frontend/pages/GroupsPage.tsx \
   app/frontend/pages/AttachmentsPage.tsx \
   app/frontend/pages/HomePage.tsx
```

- [ ] **Step 4: Delete 15 Protocol component files**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect
rm app/frontend/components/Heading.tsx \
   app/frontend/components/Prose.tsx \
   app/frontend/components/Code.tsx \
   app/frontend/components/Tag.tsx \
   app/frontend/components/Resources.tsx \
   app/frontend/components/Guides.tsx \
   app/frontend/components/Feedback.tsx \
   app/frontend/components/mdx.tsx \
   app/frontend/components/HeroPattern.tsx \
   app/frontend/components/GridPattern.tsx \
   app/frontend/components/SectionProvider.tsx \
   app/frontend/components/Search.tsx \
   app/frontend/components/MobileNavigation.tsx \
   app/frontend/components/Button.tsx \
   app/frontend/components/ThemeToggle.tsx
```

- [ ] **Step 5: Smoke-test — Vite still boots, app renders**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect && bin/dev
```

Open `/` in the browser; confirm the Chat page still loads and the sidebar renders. If any import-not-found errors appear, `grep -r` for that identifier and fix in the referencing file. Stop `bin/dev` when done.

- [ ] **Step 6: Commit**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect
git add -A app/frontend/layouts app/frontend/pages app/frontend/components
git commit -m "$(cat <<'EOF'
chore(ui): delete Protocol template scaffolding

Remove 6 Tailwind Protocol layouts (ChatLayout, DefaultLayout, Header,
Footer, Navigation, AppNavigation), 12 Protocol docs pages (Quickstart,
Sdks, Authentication, Pagination, Errors, Webhooks, Contacts,
Conversations, Messages, Groups, Attachments, Home), and 15 Protocol
components (Heading, Prose, Code, Tag, Resources, Guides, Feedback,
mdx, HeroPattern, GridPattern, SectionProvider, Search,
MobileNavigation, Button, ThemeToggle).

All were scaffolding from the Tailwind Protocol docs-site template that
was never repurposed for Care Connect. App.tsx and ChatPage.tsx were
rewired onto AppSidebarLayout in the preceding commit, so this bulk
delete leaves the runtime app unchanged.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 7: Dark-mode init script in base + spa layouts

**Spec reference:** §9.1, commit #7.

**Files:**
- Modify: `app/views/layouts/_base.html.slim`
- Modify: `app/views/layouts/spa.html.slim`

- [ ] **Step 1: Add init script to `_base.html.slim`**

Open `app/views/layouts/_base.html.slim`. The current file's `<head>` section ends around line 13 with `= yield :head`. Insert a `javascript:` filter block right after `= csp_meta_tag` and before the Inter/Switzer stylesheet link. The final head should read:

```slim
doctype html
html v="#{ENV.fetch('RELEASE_VERSION', 'devel')}" lang="en" class="h-full"
  head
    = capybara_lockstep if defined?(Capybara::Lockstep)
    title
      = content_for?(:title) ? strip_tags(yield(:title)) : t(:company_name)
    meta name="apple-mobile-web-app-title" content="Care Connect"
    meta name="viewport" content="width=device-width,initial-scale=1"
    meta name="apple-mobile-web-app-capable" content="yes"
    meta name="mobile-web-app-capable" content="yes"
    = csrf_meta_tags
    = csp_meta_tag
    javascript:
      (function(){try{var t=localStorage.getItem('theme');var p=matchMedia('(prefers-color-scheme: dark)').matches;if(t==='dark'||((!t||t==='system')&&p))document.documentElement.classList.add('dark')}catch(e){}})();
    = yield :head
    link rel="stylesheet" href="https://rsms.me/inter/inter.css"
    link rel="stylesheet" href="https://api.fontshare.com/css?f%5B%5D=switzer@400,500,600,700&display=swap"
    /! Enable PWA manifest for installable apps (make sure to enable in config/routes.rb too!)
    /= tag.link rel: "manifest", href: pwa_manifest_path(format: :json)
    = tag.link rel: "icon", href: asset_path('icon.png'), type: "image/png"
    = tag.link rel: "apple-touch-icon", href: asset_path('icon.png')
    = tag.link rel: "icon", href: asset_path('icon.svg'), type: "image/svg+xml"
    /! Includes all stylesheet files in app/assets/stylesheets
    = stylesheet_link_tag :app
    = javascript_importmap_tags
    = Sentry.get_trace_propagation_meta.html_safe
    = yield :import_module_tag
  = yield
```

Notes:
- The `javascript:` Slim filter ships with `slim` (no extra gem). Indentation: four spaces under `javascript:` (same as the rest of the file's head contents).
- The one-line minified IIFE stays on a single logical line beneath the filter — Slim preserves raw text under a `:filter` block.

- [ ] **Step 2: Update `spa.html.slim`**

Replace the full contents of `app/views/layouts/spa.html.slim` with:

```slim
doctype html
html lang="en" class="h-full"
  head
    meta charset="utf-8"
    meta name="viewport" content="width=device-width,initial-scale=1"
    title Care Connect
    = csrf_meta_tags
    javascript:
      (function(){try{var t=localStorage.getItem('theme');var p=matchMedia('(prefers-color-scheme: dark)').matches;if(t==='dark'||((!t||t==='system')&&p))document.documentElement.classList.add('dark')}catch(e){}})();
    = vite_client_tag
    = vite_react_refresh_tag
    = vite_javascript_tag 'app.tsx', type: 'module'
  body class="h-full bg-zinc-50 dark:bg-zinc-900"
    div#root
```

- [ ] **Step 3: Verify Slim renders the script**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect && bin/dev
```

Open `http://localhost:3000/accounts/sign_in`. View source. Confirm the `<script>` block appears in `<head>` before `<link rel="stylesheet">`, and that the IIFE body is present.

Also open `http://localhost:3000/` and view source. Confirm the same script appears before `vite_client_tag`.

In DevTools console on either page:
```js
localStorage.setItem('theme', 'dark'); location.reload();
```
Expected: the page reloads with `.dark` on `<html>` and dark-mode styling applied.

```js
localStorage.setItem('theme', 'light'); location.reload();
```
Expected: light mode restored.

```js
localStorage.removeItem('theme'); location.reload();
```
Expected: follows system preference.

Stop `bin/dev` when done.

- [ ] **Step 4: Commit**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect
git add app/views/layouts/_base.html.slim app/views/layouts/spa.html.slim
git commit -m "$(cat <<'EOF'
style(auth): add dark-mode init script to base + spa layouts

Inline synchronous script in <head> reads localStorage.theme (the
next-themes default key) and adds 'dark' class to <html> before first
paint. Prevents light/dark flash on the SPA and all server-rendered
pages. Handles 'dark', 'light', 'system', and unset values consistently
with the next-themes provider in app/frontend/providers.tsx.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 8: Restyle Devise Slim views

**Spec reference:** §9, commit #8.

**Files:**
- Modify: `app/views/layouts/login.html.slim`
- Modify: `app/views/accounts/sessions/new.html.slim`
- Modify: `app/views/accounts/passwords/new.html.slim`
- Modify: `app/views/accounts/passwords/edit.html.slim`
- Modify: `app/views/accounts/registrations/new.html.slim`
- Modify: `app/views/accounts/confirmations/new.html.slim`
- Modify: `app/views/accounts/unlocks/new.html.slim`
- Modify: `app/views/accounts/shared/_links.html.slim`
- Modify: `app/views/accounts/shared/_error_messages.html.slim`

- [ ] **Step 1: Update `layouts/login.html.slim`**

Replace the full contents with:

```slim
= render 'layouts/base' do
  body class="bg-zinc-50 text-zinc-950 antialiased dark:bg-zinc-950 dark:text-white"
    main class="overflow-hidden"
      div class="relative mx-auto max-w-7xl"
        div class="absolute -top-44 -right-60 h-60 w-[36rem] transform-gpu md:right-0 bg-linear-115 from-[#fff1be] from-28% via-[#ee87cb] via-70% to-[#b060ff] rotate-[-10deg] rounded-full blur-3xl"
      div class="isolate flex min-h-dvh items-center justify-center p-6 lg:p-8"
        div class="w-full max-w-md rounded-2xl bg-white p-8 shadow-lg ring-1 ring-zinc-950/5 dark:bg-zinc-900 dark:ring-white/10"
          = yield
```

- [ ] **Step 2: Update `accounts/sessions/new.html.slim`**

Replace the full contents with:

```slim
h2 class="text-2xl/8 font-semibold tracking-tight text-zinc-950 dark:text-white" Welcome back

- if flash[:alert]
  div class="mt-6 rounded-lg bg-red-50 p-4 ring-1 ring-red-200 text-sm text-red-700 dark:bg-red-500/10 dark:ring-red-500/20 dark:text-red-300"
    = flash[:alert]

= form_for(resource, as: resource_name, url: session_path(resource_name), html: { class: 'mt-8 space-y-6' }) do |f|
  div
    = f.label :email, class: 'block text-sm/6 font-medium text-zinc-950 dark:text-white'
    = f.email_field :email, required: true, autofocus: true, autocomplete: 'email',
                    class: 'mt-2 block w-full rounded-lg border-0 bg-white px-3 py-1.5 text-base/6 sm:text-sm/6 text-zinc-950 placeholder:text-zinc-500 shadow-sm ring-1 ring-inset ring-zinc-950/10 hover:ring-zinc-950/20 dark:bg-zinc-800 dark:text-white dark:placeholder:text-zinc-400 dark:ring-white/10 dark:hover:ring-white/20 focus:outline-none focus:ring-2 focus:ring-inset focus:ring-blue-500'

  div
    = f.label :password, class: 'block text-sm/6 font-medium text-zinc-950 dark:text-white'
    = f.password_field :password, required: true, autocomplete: 'current-password',
                       class: 'mt-2 block w-full rounded-lg border-0 bg-white px-3 py-1.5 text-base/6 sm:text-sm/6 text-zinc-950 placeholder:text-zinc-500 shadow-sm ring-1 ring-inset ring-zinc-950/10 hover:ring-zinc-950/20 dark:bg-zinc-800 dark:text-white dark:placeholder:text-zinc-400 dark:ring-white/10 dark:hover:ring-white/20 focus:outline-none focus:ring-2 focus:ring-inset focus:ring-blue-500'

  = f.submit 'Sign in',
             class: 'inline-flex w-full items-center justify-center gap-x-2 rounded-lg bg-zinc-950 px-3.5 py-2.5 text-sm/6 font-semibold text-white shadow-sm hover:bg-zinc-800 dark:bg-white dark:text-zinc-950 dark:hover:bg-zinc-100 focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-blue-500 disabled:opacity-50'

= render 'accounts/shared/links'
```

- [ ] **Step 3: Update `accounts/passwords/new.html.slim`**

Replace the full contents with:

```slim
h2 class="text-2xl/8 font-semibold tracking-tight text-zinc-950 dark:text-white" Forgot your password?

= form_for(resource, as: resource_name, url: password_path(resource_name), html: { method: :post, class: 'mt-8 space-y-6' }) do |f|
  = render 'accounts/shared/error_messages', resource: resource

  div
    = f.label :email, class: 'block text-sm/6 font-medium text-zinc-950 dark:text-white'
    = f.email_field :email, autofocus: true, autocomplete: 'email',
                    class: 'mt-2 block w-full rounded-lg border-0 bg-white px-3 py-1.5 text-base/6 sm:text-sm/6 text-zinc-950 placeholder:text-zinc-500 shadow-sm ring-1 ring-inset ring-zinc-950/10 hover:ring-zinc-950/20 dark:bg-zinc-800 dark:text-white dark:placeholder:text-zinc-400 dark:ring-white/10 dark:hover:ring-white/20 focus:outline-none focus:ring-2 focus:ring-inset focus:ring-blue-500'

  = f.submit 'Send me reset password instructions',
             class: 'inline-flex w-full items-center justify-center gap-x-2 rounded-lg bg-zinc-950 px-3.5 py-2.5 text-sm/6 font-semibold text-white shadow-sm hover:bg-zinc-800 dark:bg-white dark:text-zinc-950 dark:hover:bg-zinc-100 focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-blue-500 disabled:opacity-50'

= render 'accounts/shared/links'
```

- [ ] **Step 4: Update `accounts/passwords/edit.html.slim`**

Replace the full contents with:

```slim
h2 class="text-2xl/8 font-semibold tracking-tight text-zinc-950 dark:text-white" Change your password

= form_for(resource, as: resource_name, url: password_path(resource_name), html: { method: :put, class: 'mt-8 space-y-6' }) do |f|
  = render 'accounts/shared/error_messages', resource: resource
  = f.hidden_field :reset_password_token

  div
    = f.label :password, 'New password', class: 'block text-sm/6 font-medium text-zinc-950 dark:text-white'
    - if @minimum_password_length
      p class="mt-1 text-xs text-zinc-500 dark:text-zinc-400"
        = "#{@minimum_password_length} characters minimum"
    = f.password_field :password, autofocus: true, autocomplete: 'new-password',
                       class: 'mt-2 block w-full rounded-lg border-0 bg-white px-3 py-1.5 text-base/6 sm:text-sm/6 text-zinc-950 placeholder:text-zinc-500 shadow-sm ring-1 ring-inset ring-zinc-950/10 hover:ring-zinc-950/20 dark:bg-zinc-800 dark:text-white dark:placeholder:text-zinc-400 dark:ring-white/10 dark:hover:ring-white/20 focus:outline-none focus:ring-2 focus:ring-inset focus:ring-blue-500'

  div
    = f.label :password_confirmation, 'Confirm new password', class: 'block text-sm/6 font-medium text-zinc-950 dark:text-white'
    = f.password_field :password_confirmation, autocomplete: 'new-password',
                       class: 'mt-2 block w-full rounded-lg border-0 bg-white px-3 py-1.5 text-base/6 sm:text-sm/6 text-zinc-950 placeholder:text-zinc-500 shadow-sm ring-1 ring-inset ring-zinc-950/10 hover:ring-zinc-950/20 dark:bg-zinc-800 dark:text-white dark:placeholder:text-zinc-400 dark:ring-white/10 dark:hover:ring-white/20 focus:outline-none focus:ring-2 focus:ring-inset focus:ring-blue-500'

  = f.submit 'Change my password',
             class: 'inline-flex w-full items-center justify-center gap-x-2 rounded-lg bg-zinc-950 px-3.5 py-2.5 text-sm/6 font-semibold text-white shadow-sm hover:bg-zinc-800 dark:bg-white dark:text-zinc-950 dark:hover:bg-zinc-100 focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-blue-500 disabled:opacity-50'

= render 'accounts/shared/links'
```

- [ ] **Step 5: Update `accounts/registrations/new.html.slim`**

Replace the full contents with:

```slim
h2 class="text-2xl/8 font-semibold tracking-tight text-zinc-950 dark:text-white" Sign up

= form_for(resource, as: resource_name, url: registration_path(resource_name), html: { class: 'mt-8 space-y-6' }) do |f|
  = render 'accounts/shared/error_messages', resource: resource

  div
    = f.label :email, class: 'block text-sm/6 font-medium text-zinc-950 dark:text-white'
    = f.email_field :email, autofocus: true, autocomplete: 'email',
                    class: 'mt-2 block w-full rounded-lg border-0 bg-white px-3 py-1.5 text-base/6 sm:text-sm/6 text-zinc-950 placeholder:text-zinc-500 shadow-sm ring-1 ring-inset ring-zinc-950/10 hover:ring-zinc-950/20 dark:bg-zinc-800 dark:text-white dark:placeholder:text-zinc-400 dark:ring-white/10 dark:hover:ring-white/20 focus:outline-none focus:ring-2 focus:ring-inset focus:ring-blue-500'

  div
    = f.label :password, class: 'block text-sm/6 font-medium text-zinc-950 dark:text-white'
    - if @minimum_password_length
      p class="mt-1 text-xs text-zinc-500 dark:text-zinc-400"
        = "#{@minimum_password_length} characters minimum"
    = f.password_field :password, autocomplete: 'new-password',
                       class: 'mt-2 block w-full rounded-lg border-0 bg-white px-3 py-1.5 text-base/6 sm:text-sm/6 text-zinc-950 placeholder:text-zinc-500 shadow-sm ring-1 ring-inset ring-zinc-950/10 hover:ring-zinc-950/20 dark:bg-zinc-800 dark:text-white dark:placeholder:text-zinc-400 dark:ring-white/10 dark:hover:ring-white/20 focus:outline-none focus:ring-2 focus:ring-inset focus:ring-blue-500'

  div
    = f.label :password_confirmation, class: 'block text-sm/6 font-medium text-zinc-950 dark:text-white'
    = f.password_field :password_confirmation, autocomplete: 'new-password',
                       class: 'mt-2 block w-full rounded-lg border-0 bg-white px-3 py-1.5 text-base/6 sm:text-sm/6 text-zinc-950 placeholder:text-zinc-500 shadow-sm ring-1 ring-inset ring-zinc-950/10 hover:ring-zinc-950/20 dark:bg-zinc-800 dark:text-white dark:placeholder:text-zinc-400 dark:ring-white/10 dark:hover:ring-white/20 focus:outline-none focus:ring-2 focus:ring-inset focus:ring-blue-500'

  = f.submit 'Sign up',
             class: 'inline-flex w-full items-center justify-center gap-x-2 rounded-lg bg-zinc-950 px-3.5 py-2.5 text-sm/6 font-semibold text-white shadow-sm hover:bg-zinc-800 dark:bg-white dark:text-zinc-950 dark:hover:bg-zinc-100 focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-blue-500 disabled:opacity-50'

= render 'accounts/shared/links'
```

- [ ] **Step 6: Update `accounts/confirmations/new.html.slim`**

Replace the full contents with:

```slim
h2 class="text-2xl/8 font-semibold tracking-tight text-zinc-950 dark:text-white" Resend confirmation instructions

= form_for(resource, as: resource_name, url: confirmation_path(resource_name), html: { method: :post, class: 'mt-8 space-y-6' }) do |f|
  = render 'accounts/shared/error_messages', resource: resource

  div
    = f.label :email, class: 'block text-sm/6 font-medium text-zinc-950 dark:text-white'
    = f.email_field :email, autofocus: true, autocomplete: 'email',
                    value: (resource.pending_reconfirmation? ? resource.unconfirmed_email : resource.email),
                    class: 'mt-2 block w-full rounded-lg border-0 bg-white px-3 py-1.5 text-base/6 sm:text-sm/6 text-zinc-950 placeholder:text-zinc-500 shadow-sm ring-1 ring-inset ring-zinc-950/10 hover:ring-zinc-950/20 dark:bg-zinc-800 dark:text-white dark:placeholder:text-zinc-400 dark:ring-white/10 dark:hover:ring-white/20 focus:outline-none focus:ring-2 focus:ring-inset focus:ring-blue-500'

  = f.submit 'Resend confirmation instructions',
             class: 'inline-flex w-full items-center justify-center gap-x-2 rounded-lg bg-zinc-950 px-3.5 py-2.5 text-sm/6 font-semibold text-white shadow-sm hover:bg-zinc-800 dark:bg-white dark:text-zinc-950 dark:hover:bg-zinc-100 focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-blue-500 disabled:opacity-50'

= render 'accounts/shared/links'
```

- [ ] **Step 7: Update `accounts/unlocks/new.html.slim`**

Replace the full contents with:

```slim
h2 class="text-2xl/8 font-semibold tracking-tight text-zinc-950 dark:text-white" Resend unlock instructions

= form_for(resource, as: resource_name, url: unlock_path(resource_name), html: { method: :post, class: 'mt-8 space-y-6' }) do |f|
  = render 'accounts/shared/error_messages', resource: resource

  div
    = f.label :email, class: 'block text-sm/6 font-medium text-zinc-950 dark:text-white'
    = f.email_field :email, autofocus: true, autocomplete: 'email',
                    class: 'mt-2 block w-full rounded-lg border-0 bg-white px-3 py-1.5 text-base/6 sm:text-sm/6 text-zinc-950 placeholder:text-zinc-500 shadow-sm ring-1 ring-inset ring-zinc-950/10 hover:ring-zinc-950/20 dark:bg-zinc-800 dark:text-white dark:placeholder:text-zinc-400 dark:ring-white/10 dark:hover:ring-white/20 focus:outline-none focus:ring-2 focus:ring-inset focus:ring-blue-500'

  = f.submit 'Resend unlock instructions',
             class: 'inline-flex w-full items-center justify-center gap-x-2 rounded-lg bg-zinc-950 px-3.5 py-2.5 text-sm/6 font-semibold text-white shadow-sm hover:bg-zinc-800 dark:bg-white dark:text-zinc-950 dark:hover:bg-zinc-100 focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-blue-500 disabled:opacity-50'

= render 'accounts/shared/links'
```

- [ ] **Step 8: Update `accounts/shared/_links.html.slim`**

Replace the full contents with:

```slim
div class="mt-8 flex flex-col gap-2 text-center"
  - link_class = 'text-sm text-zinc-600 underline decoration-zinc-400 underline-offset-2 hover:text-zinc-950 hover:decoration-zinc-950 dark:text-zinc-400 dark:decoration-zinc-600 dark:hover:text-white dark:hover:decoration-white'
  - if controller_name != 'sessions'
    = link_to 'Log in', new_session_path(resource_name), class: link_class
  - if devise_mapping.registerable? && controller_name != 'registrations'
    = link_to 'Sign up', new_registration_path(resource_name), class: link_class
  - if devise_mapping.recoverable? && controller_name != 'passwords' && controller_name != 'registrations'
    = link_to 'Forgot your password?', new_password_path(resource_name), class: link_class
  - if devise_mapping.confirmable? && controller_name != 'confirmations'
    = link_to "Didn't receive confirmation instructions?", new_confirmation_path(resource_name), class: link_class
  - if devise_mapping.lockable? && resource_class.unlock_strategy_enabled?(:email) && controller_name != 'unlocks'
    = link_to "Didn't receive unlock instructions?", new_unlock_path(resource_name), class: link_class
  - if devise_mapping.omniauthable?
    - resource_class.omniauth_providers.each do |provider|
      = button_to "Sign in with #{OmniAuth::Utils.camelize(provider)}", omniauth_authorize_path(resource_name, provider),
                  data: { turbo: false },
                  class: 'inline-flex w-full items-center justify-center gap-x-2 rounded-lg bg-white px-3.5 py-2.5 text-sm/6 font-semibold text-zinc-950 shadow-sm ring-1 ring-zinc-950/10 hover:bg-zinc-50 dark:bg-zinc-800 dark:text-white dark:ring-white/10 dark:hover:bg-zinc-700'
```

- [ ] **Step 9: Update `accounts/shared/_error_messages.html.slim`**

Replace the full contents with:

```slim
- if resource.errors.any?
  div class="rounded-lg bg-red-50 p-4 ring-1 ring-red-200 dark:bg-red-500/10 dark:ring-red-500/20" data-turbo-cache="false"
    h3 class="text-sm font-semibold text-red-800 dark:text-red-300"
      = I18n.t('errors.messages.not_saved',
               count: resource.errors.count,
               resource: resource.class.model_name.human.downcase)
    ul class="mt-2 list-disc pl-5 text-sm text-red-700 dark:text-red-300 space-y-1"
      - resource.errors.full_messages.each do |message|
        li = message
```

- [ ] **Step 10: Browser smoke-test each auth page**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect && bin/dev
```

Visit each in the browser and verify styling matches the Catalyst aesthetic in both light and dark:

- `http://localhost:3000/accounts/sign_in` — sign-in form; submit empty to trigger flash alert styling.
- `http://localhost:3000/accounts/password/new` — request-reset form; submit empty to trigger `_error_messages` partial.
- `http://localhost:3000/accounts/confirmation/new` — if Devise `confirmable` is enabled.
- `http://localhost:3000/accounts/unlock/new` — if `lockable` is enabled.
- `http://localhost:3000/accounts/sign_up` — if `registerable` is enabled.

For each page, toggle theme via DevTools console:
```js
localStorage.setItem('theme', 'dark'); location.reload();
localStorage.setItem('theme', 'light'); location.reload();
```

Confirm: card chrome, inputs, labels, buttons, and links all have appropriate dark-mode colors; no flash on reload.

Stop `bin/dev` when done.

- [ ] **Step 11: Commit**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect
git add app/views/layouts/login.html.slim app/views/accounts
git commit -m "$(cat <<'EOF'
style(auth): restyle Devise Slim views to Catalyst aesthetic

Inline Tailwind class strings in every Devise auth template (sessions,
passwords, registrations, confirmations, unlocks) plus the shared
_links and _error_messages partials and the login layout card chrome.
Light and dark variants throughout. Error messages wrapped as a
Catalyst-style Alert; OAuth links styled as a secondary button.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 9: Migrate `CancelOrderModal` + Order/Invoice panels to Catalyst primitives

**Spec reference:** §10.1, §10.2, commit #9.

**Files:**
- Modify: `app/frontend/features/Chat/OrderCheckoutPanel/CancelOrderModal.jsx`
- Modify: `app/frontend/features/Chat/OrderCheckoutPanel/index.jsx`
- Modify: `app/frontend/features/Chat/OrderCheckoutPanel/LineItem.jsx`
- Modify: `app/frontend/features/Chat/OrderCheckoutPanel/ProductPicker.jsx`
- Modify: `app/frontend/features/Chat/OrderPaymentPanel/index.jsx`
- Modify: `app/frontend/features/Chat/OrderPaymentPanel/PaymentStep.jsx`
- Modify: `app/frontend/features/Chat/InvoicePanel/index.jsx`
- Modify: `app/frontend/features/Chat/OrderCheckoutPanel/__tests__/CancelOrderModal.test.jsx`

- [ ] **Step 1: Rewrite `CancelOrderModal.jsx`**

Replace the full contents with:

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

- [ ] **Step 2: Update `OrderCheckoutPanel/index.jsx`**

Only the primary **Pay** button at the bottom is a clear Catalyst swap target. The inline `×` close buttons in `ErrorShell`, `LoadingShell`, and the checkout card header are icon-sized inline controls; Catalyst `Button` is oversized for those — leave them native.

Add to imports at the top of the file:

```jsx
import { Button } from "@/components/catalyst/button"
```

Replace the Pay-button block near the bottom of the file:

```jsx
// Before (lines ~224-233):
<div className="flex justify-end pt-3">
  <button
    type="button"
    onClick={handlePay}
    className="px-5 py-1.5 rounded-xl text-sm font-semibold bg-teal-500 text-white hover:bg-teal-600 transition"
  >
    Pay
  </button>
</div>

// After:
<div className="flex justify-end pt-3">
  <Button type="button" onClick={handlePay} color="teal">
    Pay
  </Button>
</div>
```

If `color="teal"` does not render as expected (Catalyst's shipped color list may not include `teal`), fall back to `color="emerald"` or use `<Button>` with className override: `className="!bg-teal-500 hover:!bg-teal-600"`.

- [ ] **Step 3: Update `OrderCheckoutPanel/LineItem.jsx`, `ProductPicker.jsx`**

Open each file:

```sh
cat /Users/qen/Projects/recursiveloop/care_connect/app/frontend/features/Chat/OrderCheckoutPanel/LineItem.jsx
cat /Users/qen/Projects/recursiveloop/care_connect/app/frontend/features/Chat/OrderCheckoutPanel/ProductPicker.jsx
```

Apply these rules:

**Add at top:**
```jsx
import { Button } from "@/components/catalyst/button"
import { Input } from "@/components/catalyst/input"
```

**Swap rules:**
- Primary/CTA `<button …>Label</button>` (e.g., Add, Submit, Confirm) → `<Button onClick={…}>Label</Button>`. Use `color="red"` for destructive; `color="teal"` or `color="emerald"` for primary CTA (see fallback above).
- Secondary action buttons with solid chrome → `<Button outline>…` or `<Button plain>…`.
- **Skip** icon-only close/dismiss `<button>` elements with `aria-label="Close…"` or a single `×`/`✕`/trash-icon child — they don't map cleanly to any Catalyst variant. Leave native.
- `<input type="text|number|search">` → `<Input type="…" … />`. Preserve `value`, `onChange`, `placeholder`, `autoFocus`, `disabled`, `min`, `max`, `step`.
- If an input has an adjacent label and this isn't already using Rails form helpers, wrap in `<Field><Label>…</Label><Input …/></Field>` from `@/components/catalyst/fieldset`.

If a file turns out to be dominated by icon-only controls or ambiguous custom chrome, mark it for a follow-up PR rather than forcing a swap. Note any such deferral in the Task 9 commit message.

- [ ] **Step 4: Update `OrderPaymentPanel/index.jsx`, `PaymentStep.jsx`**

Same approach as Step 3. Read each file; add `Button`/`Input` imports; swap primary/CTA buttons and form controls. Preserve any vendor-provided (e.g., payment-gateway SDK) input elements as native — only swap controls fully managed by our code. Skip icon-only close buttons.

- [ ] **Step 5: Update `InvoicePanel/index.jsx`**

Same approach as Step 3. Swap action buttons and form inputs. Keep the `react-barcode` component untouched.

- [ ] **Step 6: Update `CancelOrderModal.test.jsx`**

The existing test was written against the manually-rendered backdrop `<div>`. Catalyst `Dialog` renders through a portal; queries scoped to the test container will fail. Read the existing test file first:

```sh
cat /Users/qen/Projects/recursiveloop/care_connect/app/frontend/features/Chat/OrderCheckoutPanel/__tests__/CancelOrderModal.test.jsx
```

Rewrite assertions to query from `screen` (which defaults to `document.body`) rather than from the `render()` return value's `container`. Typical fixes:

```jsx
// Before
const { getByRole, getByText } = render(<CancelOrderModal … />)
getByText("Cancel order?")

// After
import { render, screen } from "@testing-library/react"
render(<CancelOrderModal … />)
screen.getByRole("dialog")
screen.getByText("Cancel order?")
```

Specifically: add role-based assertions (`screen.getByRole('dialog')`), change any class-based assertions to role/text/label queries, and verify the disabled-until-matches logic still passes.

- [ ] **Step 7: Run the Chat tests**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect && npm test -- features/Chat/OrderCheckoutPanel 2>&1 | tail -30
```

Expected: all tests pass. If `CancelOrderModal.test.jsx` fails, inspect the first failure, adjust the assertion (most commonly: swap `container` for `screen`, or swap a class check for a role check), re-run.

- [ ] **Step 8: Visual smoke-test in the browser**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect && bin/dev
```

Open `http://localhost:3000/`. Trigger a checkout flow that reaches `CancelOrderModal`:
- In chat, create/fetch an order with at least one line item.
- Navigate to `/checkout/:orderIds` — the checkout panel renders.
- Remove items down to the last one — `CancelOrderModal` should open as a Catalyst Dialog.
- Verify Esc closes, backdrop click closes, red "Cancel order" button disables until you type the receipt number exactly.
- Verify `InvoicePanel` (`/invoice/:invoiceId`) renders with Catalyst-styled buttons/inputs.
- Verify `OrderPaymentPanel` (`/checkout/:orderIds/payment`) renders with Catalyst-styled controls.

Stop `bin/dev` when done.

- [ ] **Step 9: Commit**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect
git add app/frontend/features/Chat/OrderCheckoutPanel app/frontend/features/Chat/OrderPaymentPanel app/frontend/features/Chat/InvoicePanel
git commit -m "$(cat <<'EOF'
refactor(chat): migrate CancelOrderModal and panels to Catalyst primitives

CancelOrderModal: replace manual backdrop/card markup with Catalyst
Dialog + DialogTitle + DialogDescription + DialogBody + DialogActions.
Inputs wrapped in Field/Label from fieldset; buttons use Button plain
and Button color="red" variants.

OrderCheckoutPanel (index, LineItem, ProductPicker), OrderPaymentPanel
(index, PaymentStep), and InvoicePanel (index): swap native <button>
and <input> elements to Catalyst Button/Input. Vendor-controlled
payment fields left native.

Tests: CancelOrderModal.test.jsx updated to query from screen rather
than render() container (Catalyst Dialog mounts via portal).

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 10: Swap `DataTable` to Catalyst `Table`

**Spec reference:** §10.3, commit #10.

**Files:**
- Modify: `app/frontend/features/Chat/Conversation/DataTable.jsx`

- [ ] **Step 1: Rewrite `DataTable.jsx`**

Replace the full contents with:

```jsx
import { MessageTime } from "./MessageTime"
import { create_console_log } from '@/console_log'
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/catalyst/table"

const console_log = create_console_log(false, 'data-table')

function formatHeader(key) {
  return key.replace(/_/g, ' ').replace(/\b\w/g, c => c.toUpperCase())
}

const ISO_DATETIME = /^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}/
const ISO_DATE = /^\d{4}-\d{2}-\d{2}$/

function formatValue(value) {
  if (value === null || value === undefined || value === '') return '—'
  const str = String(value)
  if (ISO_DATETIME.test(str) || ISO_DATE.test(str)) {
    return <MessageTime className="w-[140px]" textColor="" time={str} />
  }
  return str
}

export function DataTable({ data }) {
  if (!data || typeof data !== 'object') return null

  const entries = Object.entries(data)
  if (entries.length === 0) return null

  return entries.map(([key, rows]) => {
    console_log({ data, key, rows }, 'render')
    if (!Array.isArray(rows) || rows.length === 0) return null

    const columns = Object.keys(rows[0])

    return (
      <div key={key} className="mt-2 overflow-x-auto">
        <Table dense>
          <TableHead>
            <TableRow>
              {columns.map((col) => (
                <TableHeader key={col}>{formatHeader(col)}</TableHeader>
              ))}
            </TableRow>
          </TableHead>
          <TableBody>
            {rows.map((row, i) => (
              <TableRow key={i}>
                {columns.map((col) => (
                  <TableCell key={col}>{formatValue(row[col])}</TableCell>
                ))}
              </TableRow>
            ))}
          </TableBody>
        </Table>
      </div>
    )
  })
}
```

- [ ] **Step 2: Run any DataTable-related tests**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect
npm test -- features/Chat/Conversation 2>&1 | tail -30
```

Expected: all tests pass. If any test asserts on old Tailwind class names (`min-w-full text-left text-xs`), swap the assertion to query by role (`screen.getByRole('table')`, `screen.getAllByRole('columnheader')`, `screen.getAllByRole('cell')`).

- [ ] **Step 3: Visual smoke-test**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect && bin/dev
```

Open `/`. Trigger an AI tool-result that returns tabular data (e.g., ask the assistant to "show customers" or "list available professionals"). Verify the table renders with Catalyst styling: zinc borders, dark-mode variants applied, column headers bold.

Stop `bin/dev` when done.

- [ ] **Step 4: Commit**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect
git add app/frontend/features/Chat/Conversation/DataTable.jsx
git commit -m "$(cat <<'EOF'
refactor(chat): swap DataTable to Catalyst Table

Conversation/DataTable renders AI tool-result tables inline. Swap the
hand-styled <table>/<thead>/<tbody> elements to Catalyst Table /
TableHead / TableHeader / TableBody / TableRow / TableCell components
in 'dense' mode. Behavior unchanged.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 11: Swap `SendButton` to Catalyst `Button`

**Spec reference:** §10.4, commit #11.

**Files:**
- Modify: `app/frontend/features/Chat/Box/SendButton.jsx`

- [ ] **Step 1: Rewrite `SendButton.jsx`**

Replace the full contents with:

```jsx
import { $getRoot, $createParagraphNode } from "lexical"
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext"
import { Button } from "@/components/catalyst/button"

export function SendButton({ onSubmit = () => {} }) {
  const [editor] = useLexicalComposerContext()

  const handleClick = () => {
    editor.update(() => {
      const text = $getRoot().getTextContent().trim()
      if (!text) return

      $getRoot().clear()
      $getRoot().append($createParagraphNode())

      onSubmit(text)
    })
  }

  return (
    <Button
      type="button"
      onClick={handleClick}
      aria-label="Send message"
      className="!rounded-full !size-7 !shrink-0 !p-0 !bg-emerald-500 !text-white hover:!bg-emerald-600 dark:!bg-emerald-500 dark:hover:!bg-emerald-600 flex items-center justify-center"
    >
      <svg viewBox="0 0 20 20" fill="currentColor" className="size-4 rotate-90" aria-hidden="true">
        <path d="M10.894 2.553a1 1 0 0 0-1.788 0l-7 14a1 1 0 0 0 1.169 1.409l5-1.429A1 1 0 0 0 9 15.571V11a1 1 0 1 1 2 0v4.571a1 1 0 0 0 .725.962l5 1.428a1 1 0 0 0 1.17-1.408l-7-14Z" />
      </svg>
    </Button>
  )
}
```

- [ ] **Step 2: Run any related tests**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect
npm test -- features/Chat/Box 2>&1 | tail -30
```

Expected: all tests pass. `SendButton` has no dedicated test but `Box/__tests__/index.test.jsx` may render it — if that test asserts on the button's class list, adjust to assert on accessible role/label instead.

- [ ] **Step 3: Visual smoke-test**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect && bin/dev
```

Open `/`. Focus the chat input, type "hello", and click the emerald circular send button. Verify:
- The button remains a 28px circle (no layout shift).
- Hover darkens to `emerald-600`.
- Clicking submits the message and clears the input.

Stop `bin/dev` when done.

- [ ] **Step 4: Commit**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect
git add app/frontend/features/Chat/Box/SendButton.jsx
git commit -m "$(cat <<'EOF'
refactor(chat): swap SendButton to Catalyst Button

Wrap the existing paper-plane icon in a Catalyst <Button> with
!-prefix className overrides to preserve the 28px circular emerald
aesthetic. Behavior (Lexical editor submit + clear) unchanged.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 12: Migrate Toolbar dropups to Catalyst `Popover`

**Spec reference:** §10.6, commit #12.

**Files:**
- Modify: `app/frontend/features/Chat/Box/Toolbar.jsx`
- Modify: `app/frontend/features/Chat/Box/ProvidersDropup.jsx`
- Modify: `app/frontend/features/Chat/Box/QueuedCustomersDropup.jsx`
- Modify: `app/frontend/features/Chat/Box/CheckingOutOrdersDropup.jsx`
- Modify: `app/frontend/features/Chat/Box/__tests__/ProvidersDropup.test.jsx`
- Modify: `app/frontend/features/Chat/Box/__tests__/QueuedCustomersDropup.test.jsx`
- Modify: `app/frontend/features/Chat/Box/__tests__/CheckingOutOrdersDropup.test.jsx`
- Modify: `app/frontend/features/Chat/Box/__tests__/index.test.jsx`

- [ ] **Step 1: Rewrite `Toolbar.jsx`**

Replace the full contents with:

```jsx
import { forwardRef, useEffect, useMemo, useState } from "react";
import { $getRoot, $createParagraphNode } from "lexical";
import { useLexicalComposerContext } from "@lexical/react/LexicalComposerContext";
import { IdentificationIcon, ChartBarIcon } from "@heroicons/react/24/solid";
import { CashRegisterIcon } from "./CashRegisterIcon";
import { ClearChatIcon } from "./ClearChatIcon";
import { QueueIcon } from "./QueueIcon";
import {
  useCareApp,
  filterCustomersByBookings,
  filterOrdersByStatus,
} from "../CareAppContext";
import { CheckingOutOrdersDropup } from "./CheckingOutOrdersDropup";
import { QueuedCustomersDropup } from "./QueuedCustomersDropup";
import { ProvidersDropup } from "./ProvidersDropup";
import {
  Popover,
  PopoverButton,
  PopoverPanel,
} from "@/components/catalyst/popover";
import { create_console_log } from "@/console_log";

const console_log = create_console_log(true, "toolbar");

function useEditorHasText() {
  const [editor] = useLexicalComposerContext();
  const [hasText, setHasText] = useState(false);

  useEffect(() => {
    return editor.registerUpdateListener(({ editorState }) => {
      editorState.read(() => {
        setHasText($getRoot().getTextContent().trim().length > 0);
      });
    });
  }, [editor]);

  return hasText;
}

function useIsNearBottom(threshold = 400) {
  const [isNearBottom, setIsNearBottom] = useState(true);

  useEffect(() => {
    function handleScroll() {
      const scrollBottom = window.innerHeight + window.scrollY;
      const docHeight = document.documentElement.scrollHeight;
      setIsNearBottom(docHeight - scrollBottom <= threshold);
    }
    handleScroll();
    window.addEventListener("scroll", handleScroll, { passive: true });
    return () => window.removeEventListener("scroll", handleScroll);
  }, [threshold]);

  return isNearBottom;
}

const BadgeButton = forwardRef(function BadgeButton(
  { badge, children, ...props },
  ref,
) {
  return (
    <button ref={ref} {...props}>
      <span className="relative inline-flex">
        {children}
        {badge > 0 && (
          <span className="absolute -top-1 -right-1 flex h-5 min-w-5 items-center justify-center rounded-full bg-red-400 px-1 text-[10px] font-bold leading-none text-white">
            {badge > 99 ? "99+" : badge}
          </span>
        )}
      </span>
    </button>
  );
});

const BADGE_BUTTON_CLASS =
  "flex size-16 items-center justify-center rounded-xl text-teal-500 dark:text-teal-400 hover:bg-white/30 dark:hover:bg-zinc-700/40 transition";

export function Toolbar() {
  const [editor] = useLexicalComposerContext();
  const hasText = useEditorHasText();
  const isNearBottom = useIsNearBottom();
  const showClear = hasText && isNearBottom;
  const { customers, orders, providers } = useCareApp();

  const queued_in_progress_customers = useMemo(
    () =>
      filterCustomersByBookings(
        customers,
        ["Upcoming", "In session"],
        (booking, _customer) => booking,
      ),
    [customers],
  );

  const checking_out_orders = useMemo(
    () => filterOrdersByStatus(orders, "checking_out"),
    [orders],
  );

  console_log({
    customers,
    orders,
    checking_out_orders,
    queued_in_progress_customers: queued_in_progress_customers.toJS(),
    providers,
  });

  function handleClear(e) {
    e.preventDefault();
    e.stopPropagation();

    editor.update(() => {
      $getRoot().clear();
      $getRoot().append($createParagraphNode());
    });

    editor.focus();
  }

  return (
    <div className="absolute bottom-full left-0 right-0 mb-2 flex items-center gap-4 rounded-2xl bg-white/20 dark:bg-zinc-800/20 backdrop-blur-xl px-2 py-2 border border-white/15 dark:border-zinc-600/20">
      <Popover>
        <PopoverButton
          as={BadgeButton}
          type="button"
          title="Customer queue"
          badge={queued_in_progress_customers.size}
          disabled={queued_in_progress_customers.size === 0}
          className={BADGE_BUTTON_CLASS}
          onMouseDown={(e) => e.preventDefault()}
        >
          <QueueIcon className="size-12" />
        </PopoverButton>
        <PopoverPanel anchor="top start" className="mb-2">
          <QueuedCustomersDropup bookings={queued_in_progress_customers} />
        </PopoverPanel>
      </Popover>

      <div className="w-px h-6 bg-zinc-400/30 dark:bg-zinc-500/30" />

      <Popover>
        <PopoverButton
          as={BadgeButton}
          type="button"
          title="Cash register"
          badge={checking_out_orders.size}
          disabled={checking_out_orders.size === 0}
          className={BADGE_BUTTON_CLASS}
          onMouseDown={(e) => e.preventDefault()}
        >
          <CashRegisterIcon className="size-12" />
        </PopoverButton>
        <PopoverPanel anchor="top start" className="mb-2">
          <CheckingOutOrdersDropup
            orders={checking_out_orders}
            onCheckout={(ids) => console_log("checkout", ids)}
          />
        </PopoverPanel>
      </Popover>

      <div className="w-px h-6 bg-zinc-400/30 dark:bg-zinc-500/30" />

      <Popover>
        <PopoverButton
          as={BadgeButton}
          type="button"
          title="Service professional"
          badge={providers.size}
          disabled={providers.size === 0}
          className={BADGE_BUTTON_CLASS}
          onMouseDown={(e) => e.preventDefault()}
        >
          <IdentificationIcon className="size-12" />
        </PopoverButton>
        <PopoverPanel anchor="top start" className="mb-2">
          <ProvidersDropup providers={providers} />
        </PopoverPanel>
      </Popover>

      <div className="w-px h-6 bg-zinc-400/30 dark:bg-zinc-500/30" />

      <button
        type="button"
        title="Analytics"
        className={BADGE_BUTTON_CLASS}
        onMouseDown={(e) => e.preventDefault()}
      >
        <ChartBarIcon className="size-12" />
      </button>

      {showClear && (
        <>
          <div className="ml-auto w-px h-6 bg-zinc-400/30 dark:bg-zinc-500/30" />
          <button
            type="button"
            title="Clear input"
            className="flex size-16 items-center justify-center rounded-xl text-zinc-400 dark:text-zinc-500 hover:text-red-400 dark:hover:text-red-400 hover:bg-white/30 dark:hover:bg-zinc-700/40 transition"
            onMouseDown={handleClear}
          >
            <ClearChatIcon className="size-10" />
          </button>
        </>
      )}
    </div>
  );
}
```

Key changes from the original:
- `BadgeButton` is now a `forwardRef` so `PopoverButton as={BadgeButton}` can attach its anchor ref.
- Three per-popup `useState` + three outside-click `useEffect` + three `useRef` deleted. HeadlessUI `Popover` handles outside-click/Esc natively.
- Each trigger is a `<Popover><PopoverButton as={BadgeButton}…><Icon/></PopoverButton><PopoverPanel …>{dropup}</PopoverPanel></Popover>`.
- The "Analytics" button and the clear-input button are untouched (they have no popover).

- [ ] **Step 2: Strip floating chrome from `ProvidersDropup.jsx`**

The dropup currently contains its own `absolute bottom-full left-0 mb-[20px]` container with ring/shadow/backdrop styling. That chrome now lives in `PopoverPanel`. Replace the outer container so the component renders only its body content.

Replace the full contents with:

```jsx
import { useRef } from "react"
import { formatTime } from "./timeUtils"

function SectionHeader({ label, count }) {
  return (
    <div className="px-4 py-1.5 flex items-center gap-2 bg-zinc-50/80 dark:bg-zinc-900/40 border-b border-zinc-200/60 dark:border-zinc-700/60">
      <span className="text-[10px] font-semibold uppercase tracking-wider text-zinc-400 dark:text-zinc-500">
        {label}
      </span>
      <span className="text-[10px] font-bold text-zinc-400 dark:text-zinc-500">{count}</span>
    </div>
  )
}

function ProviderRow({ provider }) {
  const isInSession = provider.availability === "busy"
  const queue = provider.in_progress_queue

  return (
    <div className="px-4 py-2.5 flex items-start gap-3 border-b border-zinc-100/60 dark:border-zinc-700/40 last:border-0">
      <span className={`flex-shrink-0 mt-[7px] size-2 rounded-full ${isInSession ? "bg-teal-500" : "bg-green-400"}`} />

      <div className="flex-1 min-w-0">
        <div className="flex items-center gap-2">
          <span className="text-sm font-medium text-zinc-800 dark:text-zinc-100 truncate">
            {provider.name}
          </span>
          <span className="flex-shrink-0 text-xs text-zinc-400 dark:text-zinc-500">
            {provider.code}
          </span>
        </div>

        {isInSession && queue ? (
          <>
            <span className="block text-xs text-zinc-500 dark:text-zinc-400 truncate mt-0.5">
              {queue["customer_full_name"]}
              <span className="text-zinc-300 dark:text-zinc-600 mx-1">·</span>
              {queue["service"]}
            </span>
            <span className="block text-[11px] text-teal-500 dark:text-teal-400 mt-0.5">
              {queue["in_session_since"] ? `Since ${formatTime(queue["in_session_since"])}` : "In session"}
            </span>
          </>
        ) : (
          <span className="block text-[11px] text-green-500 dark:text-green-400 mt-0.5">
            Available
          </span>
        )}
      </div>

      {isInSession && queue && (
        <span className="flex-shrink-0 text-xs text-zinc-300 dark:text-zinc-600 mt-0.5">
          #{queue["position"]}
        </span>
      )}
    </div>
  )
}

export function ProvidersDropup({ providers }) {
  const inSession = providers.filter(p => p.availability === "busy")
  const available = providers.filter(p => p.availability === "available")
  const inSessionRef = useRef(null)
  const availableRef = useRef(null)

  function scrollTo(ref) {
    ref.current?.scrollIntoView({ behavior: "smooth", block: "start" })
  }

  return (
    <div className="min-w-[320px] overflow-hidden rounded-xl">
      <div className="px-4 py-2.5 border-b border-zinc-200/60 dark:border-zinc-700/60 flex items-center justify-between">
        <span className="text-xs font-semibold uppercase tracking-wider text-zinc-500 dark:text-zinc-400">Providers</span>
        <span className="text-xs font-bold text-teal-500">{providers.size}</span>
      </div>

      <div className="max-h-64 overflow-y-auto">
        {inSession.size > 0 && (
          <>
            <div ref={inSessionRef}>
              <SectionHeader label="In session" count={inSession.size} />
            </div>
            {inSession.toArray().map((p, i) => (
              <ProviderRow key={p.code ?? i} provider={p} />
            ))}
          </>
        )}
        {available.size > 0 && (
          <>
            <div ref={availableRef}>
              <SectionHeader label="Available" count={available.size} />
            </div>
            {available.toArray().map((p, i) => (
              <ProviderRow key={p.code ?? i} provider={p} />
            ))}
          </>
        )}
      </div>

      <div className="px-4 py-2 border-t border-zinc-200/60 dark:border-zinc-700/60 flex items-center gap-4">
        <button
          type="button"
          onClick={() => scrollTo(inSessionRef)}
          className="flex items-center gap-1.5 text-xs text-zinc-500 dark:text-zinc-400 hover:text-teal-600 dark:hover:text-teal-400 transition"
        >
          <span className="size-2 rounded-full bg-teal-500 inline-block" />
          <span className="font-semibold text-teal-600 dark:text-teal-400">{inSession.size}</span>
          in session
        </button>
        <button
          type="button"
          onClick={() => scrollTo(availableRef)}
          className="flex items-center gap-1.5 text-xs text-zinc-500 dark:text-zinc-400 hover:text-zinc-800 dark:hover:text-zinc-200 transition"
        >
          <span className="size-2 rounded-full bg-green-400 inline-block" />
          <span className="font-semibold text-zinc-600 dark:text-zinc-300">{available.size}</span>
          available
        </button>
      </div>
    </div>
  )
}
```

Changes: outer wrapper no longer has `absolute bottom-full left-0 mb-[20px]`, `bg-white/95`, `backdrop-blur-xl`, `shadow-xl`, or `border` — those are now supplied by `PopoverPanel`. The dropup is now a pure presentational panel body with `min-w-[320px]` and `overflow-hidden rounded-xl`.

- [ ] **Step 3: Strip floating chrome from `QueuedCustomersDropup.jsx`**

Read the current file:

```sh
cat /Users/qen/Projects/recursiveloop/care_connect/app/frontend/features/Chat/Box/QueuedCustomersDropup.jsx
```

Apply the same pattern: replace the outer wrapper (which has `absolute bottom-full left-0 mb-[20px] … bg-white/95 … shadow-xl … border`) with `<div className="min-w-[320px] overflow-hidden rounded-xl">`. Keep internal section layout and styling untouched.

- [ ] **Step 4: Strip floating chrome from `CheckingOutOrdersDropup.jsx`**

Same as Step 3, for `CheckingOutOrdersDropup.jsx`. Preserve the `onCheckout` callback prop.

- [ ] **Step 5: Update dropup tests**

The three `__tests__/*Dropup.test.jsx` files render each dropup directly. Today they work because the dropup rendered its own outer container. After the refactor, the dropup is still a valid React element — tests should still render fine **if** they don't assert on the now-removed outer classes.

Read the first test file:

```sh
cat /Users/qen/Projects/recursiveloop/care_connect/app/frontend/features/Chat/Box/__tests__/ProvidersDropup.test.jsx
```

If the test asserts on classes like `absolute`, `backdrop-blur-xl`, or `shadow-xl`, remove those assertions (role- and text-based queries still pass). Leave the rest of the test untouched.

Repeat for `QueuedCustomersDropup.test.jsx` and `CheckingOutOrdersDropup.test.jsx`.

- [ ] **Step 6: Update `Box/__tests__/index.test.jsx`**

Read the file:

```sh
cat /Users/qen/Projects/recursiveloop/care_connect/app/frontend/features/Chat/Box/__tests__/index.test.jsx
```

The Toolbar is rendered through `ChatBox`. Any test that opens a dropup via the old `queueOpen` `useState` trigger now clicks a `PopoverButton` and expects a `PopoverPanel`. HeadlessUI mounts `PopoverPanel` content in-flow (not portal) when `anchor` is set, so assertions can stay with role-based queries.

Typical fix if a test does:
```jsx
fireEvent.click(getByTitle("Customer queue"))
expect(getByText("…")).toBeInTheDocument()
```
— this still works because `PopoverButton as={BadgeButton}` preserves `title`, and HeadlessUI toggles the panel open on click.

If assertions check for class-based visibility, change to role (`getByRole('dialog')` — HeadlessUI `PopoverPanel` has role `dialog` by default) or the text of a known element inside the dropup.

- [ ] **Step 7: Run the Box tests**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect
npm test -- features/Chat/Box 2>&1 | tail -50
```

Expected: all tests pass. Iterate until green. Common fixes:
- `fireEvent.mouseDown` → `fireEvent.click` when using HeadlessUI (Popover opens on click, not mousedown).
- Assertions on `.contains(".absolute")` → `.toBeInTheDocument()`.

- [ ] **Step 8: Visual smoke-test**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect && bin/dev
```

Open `/`. Focus the chat input so the Toolbar appears. For each of the three toolbar buttons (Queue, Cash Register, Providers):

1. Click — popover opens above the button with the dropup content.
2. Click again — popover closes.
3. Press Esc while open — popover closes.
4. Click elsewhere while open — popover closes.
5. Visual: floating card has rounded-xl corners, ring, shadow, and appropriate light/dark backdrop blur.

Stop `bin/dev` when done.

- [ ] **Step 9: Commit**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect
git add app/frontend/features/Chat/Box
git commit -m "$(cat <<'EOF'
refactor(chat): migrate Toolbar dropups to Catalyst Popover

Replace per-popup useState + outside-click useEffect + useRef with
HeadlessUI Popover (via the custom Catalyst Popover primitive). Each
toolbar trigger is now a <PopoverButton as={BadgeButton}/> and each
dropup is a <PopoverPanel> child. BadgeButton converted to forwardRef
so HeadlessUI can attach the anchor ref.

The three dropup components (Providers, QueuedCustomers,
CheckingOutOrders) become pure presentational bodies — own absolute
positioning, backdrop-blur, shadow, and ring removed (now supplied by
PopoverPanel).

Tests updated to use role/text queries instead of class-based
visibility assertions.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 13: Fix remaining Chat feature tests + remove dead specs

**Spec reference:** commit #13.

**Files:**
- Run: full Jest suite
- Modify: any failing `__tests__` files in `features/Chat/**`
- Delete: any Jest test that imported a deleted file

- [ ] **Step 1: Run the full Jest suite and capture failures**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect
npm test 2>&1 | tee /tmp/catalyst-jest.log | tail -80
```

Expected: most tests pass. Failures will fall into categories:

1. **Import errors** — test imports a deleted file (e.g., `Heading`, `Button`, etc. from `components/`). Since deletion in Task 6 confirmed no component test co-locations existed, this should be rare. Delete any test file that imports a deleted module.
2. **DOM class-based assertions** — test queries by class name that changed. Swap to role/text/label queries.
3. **Portal-mounted elements** — after Dialog migrations in Task 9, some tests query via `container` instead of `screen`. Swap to `screen.getBy*`.
4. **Popover open state** — after Task 12, dropup tests rendered outside a `Popover` work fine for render-only tests; integration tests need a click-to-open step.

- [ ] **Step 2: For each failing test, identify and fix**

Open each failing test file listed in `/tmp/catalyst-jest.log`. Read it; apply the matching category fix from Step 1; re-run that single file:

```sh
cd /Users/qen/Projects/recursiveloop/care_connect
npm test -- path/to/file.test.jsx 2>&1 | tail -30
```

Repeat until the single test passes, then move on to the next.

- [ ] **Step 3: Run the full suite again**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect
npm test 2>&1 | tail -30
```

Expected: all tests pass. Final line should include `Tests: … passed` with no failures.

- [ ] **Step 4: Commit**

If any files changed, commit them:

```sh
cd /Users/qen/Projects/recursiveloop/care_connect
git add -A
git status         # review
git commit -m "$(cat <<'EOF'
test: update Chat feature tests after Catalyst migration

Swap class-based DOM assertions for role/text queries; adjust portal-
mounted Dialog queries to use screen.getBy*; update Popover tests to
trigger open via click. Remove any tests that imported deleted Protocol
components.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

If nothing changed (all tests already passed after Tasks 9-12), skip the commit.

---

## Task 14: Run linters and finalize

**Spec reference:** commit #14.

**Files:**
- Run: `npm run lint`, `npm run fix`, `with-rvm bin/rake`
- Modify: whatever the linters flag

- [ ] **Step 1: Run JS linters**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect
npm run lint 2>&1 | tail -40
```

Expected: no errors. Warnings acceptable if they pre-existed.

- [ ] **Step 2: Auto-fix anything safe**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect
npm run fix 2>&1 | tail -20
```

- [ ] **Step 3: Re-run linters to confirm clean**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect
npm run lint 2>&1 | tail -20
```

Expected: no errors.

- [ ] **Step 4: Run Ruby linters and specs**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect
with-rvm bin/rake 2>&1 | tail -40
```

Expected: green. `bin/rake` runs `spec erb_lint eslint stylelint rubocop` per `CLAUDE.md`. Any Ruby/Slim changes in Tasks 7-8 should not have introduced Ruby lint issues (no .rb files were modified), but surface any via the stdout and fix.

- [ ] **Step 5: Final end-to-end manual verification (go through spec §12)**

```sh
cd /Users/qen/Projects/recursiveloop/care_connect && bin/dev
```

Go through the manual verification checklist from the spec (§12, items 1-15):

1. Desktop `/` — Chat renders, sidebar 256px, no top bar.
2. Collapse toggle shrinks sidebar to 64px, labels hidden, icons centered.
3. Reload — collapsed state persists.
4. `/dashboards`, `/staff`, `/customers`, `/catalogs` — placeholders render.
5. Mobile viewport — hamburger opens slide-over.
6. Account dropdown → Theme → Dark — dark mode applies; reload keeps theme.
7. `/checkout/:orderIds`, `/checkout/:orderIds/payment`, `/invoice/:invoiceId` — side panels render.
8. `/accounts/sign_in` — Catalyst form styling.
9. `/accounts/password/new`, `password/edit?reset_password_token=…`, `sign_up`, `confirmation/new`, `unlock/new` — all styled light + dark.
10. No-FOUC on `/` and `/accounts/sign_in` in Slow 3G.
11. `CancelOrderModal` — role="dialog", Esc/backdrop close, red button gating works.
12. Toolbar popovers — open on click, close on click/outside/Esc, three triggers work.
13. Send a chat message — circular emerald button, no layout shift.
14. AI tool-result table renders with Catalyst styling.

Stop `bin/dev` when done. If any check fails, go back to the relevant task, fix, commit on top.

- [ ] **Step 6: Commit any linter residue**

If `npm run fix` or step-4 tooling modified files:

```sh
cd /Users/qen/Projects/recursiveloop/care_connect
git status
git diff --stat
git add -A
git commit -m "$(cat <<'EOF'
chore: run linters

Auto-fix prettier/eslint violations introduced during the Catalyst
migration.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

If nothing changed, skip this commit.

---

## Done

All 14 staged commits landed on `catalyst-ui-kit`. Push when ready:

```sh
git log --oneline master..HEAD
# review the 14 commits; confirm spec-aligned ordering
git push -u origin catalyst-ui-kit
```

Open a PR with:
- Title: `feat(ui): migrate frontend + auth views to Catalyst UI kit`
- Body: link to the spec at `docs/superpowers/specs/2026-04-18-catalyst-ui-migration-design.md`.
- Test plan checklist: copy the 15 items from spec §12.

## Out of scope (post-merge follow-ups — spec §14)

- Wiring `WorkspaceDropdown` / `AccountDropdown` to real tenant + account data hooks.
- Populating `/dashboards`, `/staff`, `/customers`, `/catalogs` with real pages.
- Migrating `Conversation/index.jsx` message-list rendering to Catalyst primitives.
- Swapping `Conversation/UserAvatar.jsx` / `AIAvatar.jsx` to Catalyst `Avatar` — spec §10.5 deferred the decision to implementation. If the files turn out to be plain circular `<div>` with initials/gradient, a clean swap is a small follow-up; if they include animated "thinking" states, keep native.
- Any Order/Invoice/Payment-panel file where the primitive swap in Task 9 turned out too tangled to land cleanly — defer that file to its own PR (note in the Task 9 commit message).
