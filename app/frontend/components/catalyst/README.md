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
- `catalyst.d.ts` — ambient type shim declaring loose React component types
  for the vendored `.jsx` modules consumed from `.tsx` code. Lets `strict`
  TypeScript consumers import Catalyst without requiring us to rewrite the
  upstream `.jsx` files in TypeScript. Extend module blocks as additional
  Catalyst modules get consumed from `.tsx`.

## Updating

Download the latest Catalyst ZIP, extract `javascript/` into
`docs/catalyst-ui-kit/`, then diff against this directory:

    diff -u docs/catalyst-ui-kit/javascript/ app/frontend/components/catalyst/

Apply upstream changes to pristine files. For adapted (`link.jsx`) or custom
(`popover.jsx`) files, review the upstream diff by hand.
