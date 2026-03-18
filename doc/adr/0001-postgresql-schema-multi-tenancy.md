# ADR 0001 — PostgreSQL Schema-Based Multi-Tenancy

## Status

Accepted

## Context

care_connect serves multiple independent organizations (e.g. clinics, wellness centers).
Each organization's data must be isolated: one tenant must never be able to read or
accidentally corrupt another tenant's records.

Three common strategies were available:

1. **Row-level isolation** — a `tenant_id` column on every table, enforced via scopes.
2. **Separate databases** — one PostgreSQL database per tenant.
3. **PostgreSQL schemas** — one schema per tenant within a single database.

Row-level isolation is error-prone; a missing scope leaks data across tenants.
Separate databases make migrations and infrastructure expensive.

## Decision

Use PostgreSQL schema-based multi-tenancy via the `ros-apartment` gem.

Each `Organization` maps to a PostgreSQL schema named by its `tenant_name` (a
parameterized, URL-safe string). A small set of *public* (cross-tenant) models are
explicitly excluded from tenancy and live in the `public` schema:

- `Organization`, `Affiliation`, `Account`, `Admin`
- `Contact::Record` (and all STI subtypes)
- `GoodJob::*`

All other models (`Provider::Profile`, `Customer::Record`, `Calendar::*`,
`Conversation::*`, `Patient::Record`, etc.) are tenant-scoped automatically.

Tenant switching is performed via:

```ruby
organization.switch { ... }   # block-scoped switch
organization.switch!          # persistent switch (use with care)
Apartment::Tenant.current     # read current tenant name
```

Subdomain-based routing (`Apartment::Elevators::Subdomain`) resolves the tenant on
each HTTP request.

## Consequences

**Positive**
- Strong data isolation with no risk of missing a scope.
- Standard Rails migrations run across all tenant schemas automatically.
- PostgreSQL `search_path` keeps queries clean — no `tenant_id` columns needed.

**Negative / Trade-offs**
- Models with `uuid` primary keys cannot be tenant-scoped and still use `audited` or
  `public_activity` directly — those gems require integer PKs. The workaround is to
  keep such models public and use associated audits (see ADR 0002).
- Tenant switching must be explicit in background jobs and cron tasks; forgetting to
  switch leaves the job running in the `public` schema.
- `GoodJob::*` models must remain in the public schema so the job runner can see all
  queued work across tenants.
