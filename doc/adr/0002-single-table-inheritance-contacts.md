# ADR 0002 — Single-Table Inheritance for Contact Types

## Status

Accepted

## Context

People and organizations in care_connect have multiple kinds of contact information:
email addresses, phone numbers, physical addresses, Facebook Messenger IDs, Facebook
Page IDs, and Instagram handles. The access patterns are uniform (find primary contact
of a given type for an owner), but each subtype carries a different shape of data and
behavior (e.g. `Contact::Messenger` sends messages via the Graph API;
`Contact::FacebookPage` holds a page access token).

Multiple contact types need to be associated with several different parent models
(`Account`, `Organization`, `Provider::Profile`, `Practitioner::Organization`), making
a single foreign key impractical.

## Decision

Use **Single-Table Inheritance (STI)** on a single `contact_records` table with a
polymorphic `owner` association.

```
Contact::Record        (base, public schema)
  ├── Contact::Address
  ├── Contact::Email
  ├── Contact::Number
  ├── Contact::Messenger     (extends with Graph API messaging)
  ├── Contact::FacebookPage  (extends with page token management)
  └── Contact::Instagram
```

The `HasManyContacts` concern is mixed into any model that owns contacts, providing
`contacts.email`, `contacts.number`, `contacts.address`, `contacts.messenger`, etc.
as named accessors on the association proxy.

`Contact::Record` lives in the **public schema** so that a single Messenger or
Facebook Page identity can be shared across tenant boundaries (e.g. a user chatting
before they are linked to a specific organization).

## Consequences

**Positive**
- A single table and one `has_many :contacts` concern handles all contact types on
  any model with zero duplication.
- New contact types (e.g. WhatsApp) are added by creating a new subclass — no
  migration needed beyond the parent table.
- The polymorphic `owner` allows any model to gain contact capability via a mixin.

**Negative / Trade-offs**
- The `contact_records` table has sparse columns (address-specific columns are
  `ignored_columns` on `Contact::Messenger`).
- Querying "all email addresses across the system" requires a `where(type:)` filter;
  STI type column must always be set correctly.
- Because `Contact::Record` is public (not tenant-scoped), contact records for
  tenant-only models (e.g. `Provider::Profile`) still live in the public schema,
  which requires care when switching tenants.
