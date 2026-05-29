# Staff CRUD & Working Hours Design

**Date:** 2026-05-29
**Scope:** Provider::Profile CRUD UI + Calendar::WorkingHour CRUD UI

---

## Overview

A full CRUD interface for staff (`Provider::Profile`) under the `/staff` route, plus a nested working hours management page at `/staff/:id/working-hours`. The working hours form is built as a reusable component because `Calendar::WorkingHour` is polymorphic by design.

---

## Routes

### React Router (client-side)

| Path | Component | Description |
|---|---|---|
| `/staff` | `StaffPage` | Staff index — list all |
| `/staff/new` | `StaffFormPage` | Create new staff |
| `/staff/:id/edit` | `StaffFormPage` | Edit existing staff |
| `/staff/:id/working-hours` | `WorkingHoursPage` | Manage working hour slots |

### Rails API

```ruby
namespace :api do
  resources :staff, only: [:index, :show, :create, :update, :destroy] do
    resources :working_hours, only: [:index, :create, :update, :destroy]
  end
end
```

---

## Frontend Structure

```
app/frontend/
  pages/
    StaffPage.tsx
    StaffFormPage.tsx
    WorkingHoursPage.tsx
  features/
    Staff/
      StaffList.tsx
      StaffForm.tsx
      WorkingHours/
        WorkingHourList.tsx
        WorkingHourForm.tsx
```

---

## Staff Index (`/staff`)

```
┌─ Sidebar ──┬─────────────────────────────────────────────┐
│            │  Staff                         [+ New Staff] │
│ Assistant  │  ─────────────────────────────────────────── │
│ Dashboard  │  Search: [________________________________]  │
│ Staff ◀    │                                              │
│ Customers  │  Code    Name           Status    Actions    │
│ Catalogs   │  ─────────────────────────────────────────── │
│            │  P-ABC   John Doe        Active   [Edit] [⋮] │
│            │  P-XYZ   Jane Smith      Active   [Edit] [⋮] │
│            │  P-DEF   Mike Lee        Inactive [Edit] [⋮] │
└────────────┴─────────────────────────────────────────────┘
  [⋮] dropdown → Working Hours | Delete
```

- Search filters by name or code (uses existing `Provider::Profile.search` scope)
- `[Edit]` navigates to `/staff/:id/edit`
- `[⋮] → Working Hours` navigates to `/staff/:id/working-hours`
- `[⋮] → Delete` sends `DELETE /api/staff/:id`

---

## Staff Form (`/staff/new`, `/staff/:id/edit`)

```
┌─ Sidebar ──┬─────────────────────────────────────────────┐
│            │  ← Back to Staff                            │
│            │  New Staff   (or: Edit John Doe)            │
│            │  ─────────────────────────────────────────── │
│            │  Name   [________________________________]  │
│            │                                             │
│            │  Settings                                   │
│            │  Status [▼ Active    ] Locale [▼ en      ] │
│            │  Timezone [▼ Asia/Manila       ]            │
│            │  Commission Modifier [___] %                │
│            │                                             │
│            │  Contacts                                   │
│            │  Email   [________________________________] │
│            │  Phone   [________________________________] │
│            │  Address [________________________________] │
│            │                                             │
│            │                    [Cancel]  [Save Staff]  │
└────────────┴─────────────────────────────────────────────┘
```

### Name parsing

Only a single `name` field is presented. The backend (`PersonalDetails` concern) automatically parses it into `first_name`, `last_name`, `middle_name`, `name_prefix`, `name_suffix`, and `gender` via the `nameable` gem.

### Controller

`Api::StaffController` wrapping `Provider::Profile`. Permitted params: `name`, `status`, `locale`, `timezone`, `commission_modifier`, plus nested contacts (`email`, `phone`, `address`).

---

## Working Hours Page (`/staff/:id/working-hours`)

```
┌─ Sidebar ──┬─────────────────────────────────────────────┐
│            │  ← John Doe (P-ABC)                         │
│            │  Working Hours                  [+ Add Slot]│
│            │  ─────────────────────────────────────────── │
│            │  Monday                                      │
│            │    09:00 – 12:00   slots: 30  [Edit][Delete]│
│            │    14:00 – 17:00   slots: 30  [Edit][Delete]│
│            │                                             │
│            │  Tuesday                                    │
│            │    09:00 – 17:00   slots: 30  [Edit][Delete]│
│            │                                             │
│            │  Wednesday                                  │
│            │    (no slots)                               │
│            │                                             │
│            │  ── Inline Form (Add / Edit) ─────────────  │
│            │  Day  [▼ Monday  ] From [09:00] To [17:00]  │
│            │  Slots [___]  ← only when showSlots=true    │
│            │  Timezone [▼ Asia/Manila ] ← only when      │
│            │                             showTimezone=true│
│            │                        [Cancel]  [Save]     │
└────────────┴─────────────────────────────────────────────┘
```

Slots are grouped by day name, ordered Sun–Sat. `[+ Add Slot]` and `[Edit]` both expand the same inline form at the top of the list.

---

## `WorkingHourForm` Component

A reusable component. `Calendar::WorkingHour` is polymorphic, so this form can be used for any owner type beyond staff.

### Props

| Prop | Type | Default | Description |
|---|---|---|---|
| `ownerId` | `number \| string` | required | Polymorphic owner ID |
| `ownerType` | `string` | required | e.g. `"Provider::Profile"` |
| `showSlots` | `boolean` | `false` | Show the slots input |
| `showTimezone` | `boolean` | `false` | Show the timezone input |
| `workingHour` | `object \| null` | `null` | Present = edit mode, null = create mode |
| `onSave` | `() => void` | required | Called after successful save |
| `onCancel` | `() => void` | required | Called on cancel |

### Usage on staff working hours page

```jsx
<WorkingHourForm
  ownerId={staffId}
  ownerType="Provider::Profile"
  showSlots={true}
  showTimezone={false}
  workingHour={editingSlot}
  onSave={refetch}
  onCancel={() => setEditingSlot(null)}
/>
```

---

## API Behavior

### `POST /api/staff/:id/working_hours`

- `slots` omitted → defaults to `1` on the server
- `timezone` omitted → defaults to `Organization.current.timezone` on the server

### Controller

`Api::Staff::WorkingHoursController`. Permitted params: `wday`, `opening`, `closing`, `slots?`, `timezone?`.

### Time format note

`opening` and `closing` are stored as integer hours (`9`, `17`). The frontend displays them as `HH:MM` strings and must convert on read (`9 → "09:00"`) and on submit (`"09:00" → 9`).

---

## Backend Controllers

| Controller | Model | Notes |
|---|---|---|
| `Api::StaffController` | `Provider::Profile` | Standard CRUD, tenant-scoped |
| `Api::Staff::WorkingHoursController` | `Calendar::WorkingHour` | Nested under staff, polymorphic owner |

---

## Testing

- **RSpec:** `Api::StaffController` and `Api::Staff::WorkingHoursController` request specs
- **Jest + RTL:** `StaffList`, `StaffForm`, `WorkingHourList`, `WorkingHourForm` component tests
- WorkingHourForm tests cover all prop combinations: `showSlots` × `showTimezone`
