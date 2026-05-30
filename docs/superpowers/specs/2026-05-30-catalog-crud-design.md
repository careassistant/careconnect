# Catalog CRUD Design

**Date:** 2026-05-30
**Scope:** Services and Products list + create/update/delete behind admin-only policy

---

## Overview

Add a full CRUD interface for `Catalog::Service` and `Catalog::Product` — the two
catalog item types used in orders and commission calculations. Reads are open to all
authenticated accounts; writes (create, update, destroy) are restricted to accounts
with `admin` or `owner` role in the current tenant via **Action Policy**.

---

## Architecture

### Backend

**Gem:** `action_policy` — added to Gemfile.

**Policy classes:**

```
app/policies/
  application_policy.rb       # base: defines admin? helper
  catalog/
    service_policy.rb
    product_policy.rb
```

`ApplicationPolicy` reads `user.roles` (the bitmask returned by
`Account#roles` on the current tenant's `Affiliation`). Both catalog
policies share identical rules: index/show open, create/update/destroy
admin-only.

**API controllers** (new):

```
app/controllers/api/catalog/
  services_controller.rb      # index, show, create, update, destroy
  products_controller.rb      # index, show, create, update, destroy
```

Both inherit `API::BaseController` (already has `authenticate_account!` +
`switch_tenant!`). Each mutating action calls `authorize record_or_class`
before executing. Validation errors render `{errors: [...]}` with
`422 Unprocessable Entity`.

**Routes** (added under `namespace :api`):

```ruby
namespace :catalog do
  resources :services, only: [:index, :show, :create, :update, :destroy]
  resources :products, only: [:index, :show, :create, :update, :destroy]
end
```

**JSON shape:**

```json
{
  "id": 1,
  "code": "SVC-ABC1",
  "name": "Haircut",
  "description": "...",
  "price": "350.00",
  "status": "available",
  "commission_rate": 30,
  "max_commission_rate": 40
}
```

Product adds `"sku"`.

---

### Frontend

**New files:**

```
app/frontend/
  features/Catalog/
    useCatalog.ts             # React Query hooks for services + products
    CatalogList.tsx           # shared table (code, name, price, status, actions)
    ServiceForm.tsx           # form for service fields
    ProductForm.tsx           # form for product fields (adds SKU field)
  pages/
    CatalogPage.tsx           # tabbed list: Services | Products
    ServiceFormPage.tsx       # new/edit wrapper for ServiceForm
    ProductFormPage.tsx       # new/edit wrapper for ProductForm
```

**Routes added to `App.tsx`:**

```tsx
<Route path="/catalogs" element={<CatalogPage />} />
<Route path="/catalogs/services/new" element={<ServiceFormPage />} />
<Route path="/catalogs/services/:id/edit" element={<ServiceFormPage />} />
<Route path="/catalogs/products/new" element={<ProductFormPage />} />
<Route path="/catalogs/products/:id/edit" element={<ProductFormPage />} />
```

The existing placeholder `<Route path="/catalogs/*" element={<div>Catalogs</div>} />`
is replaced.

**Admin gate in the UI:**

The session/me endpoint (to be confirmed or added) exposes `roles` for the
current account. `useCatalog.ts` exports a `useIsAdmin()` hook that reads this.
Edit buttons, the New Item dropdown, and Delete menu items are conditionally
rendered based on `isAdmin`. The API enforces the same rule server-side —
frontend hiding is UX-only.

**`CatalogList` columns:** Code · Name · Price · Status badge · Actions (Edit + ⋮ with Delete)

**Forms:**

| Field | Service | Product |
|-------|---------|---------|
| Name | ✓ | ✓ |
| Description | ✓ | ✓ |
| Price | ✓ | ✓ |
| SKU | — | ✓ (auto-filled from code if blank) |
| Status | available / unavailable | available / out_of_stock |
| Commission Rate (%) | ✓ | ✓ |
| Max Commission Rate (%) | ✓ | ✓ |

---

## Action Policy Setup

```ruby
# Gemfile
gem "action_policy"
```

```ruby
# app/policies/application_policy.rb
class ApplicationPolicy < ActionPolicy::Base
  private
  def admin?
    user.roles.admin? || user.roles.owner?
  end
end
```

```ruby
# app/policies/catalog/service_policy.rb
class Catalog::ServicePolicy < ApplicationPolicy
  def index?  = true
  def show?   = true
  def create? = admin?
  def update? = admin?
  def destroy? = admin?
end
```

`Catalog::ProductPolicy` is identical with `Product` scope.

Controllers call `authorize! record` (Action Policy's bang form — raises
`ActionPolicy::Unauthorized` on failure). A `rescue_from` in
`API::BaseController` renders `{error: "forbidden"}` with `403`.

---

## Session / Roles Endpoint (new)

`GET /api/me` — new endpoint added as part of this work.

```ruby
# app/controllers/api/me_controller.rb
module API
  class MeController < API::BaseController
    def show
      affiliation = Organization.current.affiliations.find_by!(account: current_account)
      render json: {
        id:    current_account.id,
        name:  current_account.full_name,
        roles: affiliation.roles.to_a   # e.g. ["admin"] or ["owner", "admin"]
      }
    end
  end
end
```

Added to `config/routes/api.rb`:

```ruby
resource :me, only: [:show]
```

`useIsAdmin()` hook in `useCatalog.ts` queries `GET /api/me` and returns
`true` if roles includes `"admin"` or `"owner"`. Cached by React Query with
a long stale time (5 min). The API enforces the same rule server-side —
frontend hiding is UX-only.

---

## AppSidebar

Add a "Catalog" nav link pointing to `/catalogs`. Follows the same pattern
as the existing sidebar links.

---

## Testing

**Backend (RSpec):**
- `Catalog::ServicePolicy` spec: index/show allowed for any account; create/update/destroy allowed only for admin/owner, denied for user role
- `Catalog::ProductPolicy` spec: same matrix
- `API::Catalog::ServicesController` request spec: 401 when unauthenticated; 403 when non-admin hits create/update/destroy; 200/201/204 for valid admin requests
- `API::Catalog::ProductsController` request spec: same matrix

**Frontend (Jest + RTL):**
- `CatalogPage`: renders Services tab by default; switches to Products on tab click
- `CatalogList`: hides Edit/Delete when `isAdmin = false`; shows them when `isAdmin = true`
- `ServiceForm` / `ProductForm`: renders all fields; submits correct payload

---

## Out of Scope

- Soft-delete / archive UI (models use `acts_as_paranoid` — restore is a future concern)
- Bulk operations
- Image/media uploads
- Catalog item reordering
