# ADR 0007 — Facebook Messenger as Primary Chat Interface

## Status

Accepted

## Context

The application needs a conversational interface for two audiences:
1. **Providers** (clinic staff) — to operate their day-to-day queue and patient
   management via an AI assistant.
2. **Customers/Patients** — to schedule appointments and interact with their care
   provider's organization.

A custom web chat UI would require building authentication, notification delivery,
and mobile clients. The target market (Philippines) has very high Facebook Messenger
adoption, making it a natural zero-install channel for both staff and patients.

## Decision

Use **Facebook Messenger** as the primary chat interface via the Messenger Platform
webhook API.

A single webhook endpoint (`POST /webhooks/messenger/assistant`) receives all
incoming messages. The routing logic is based on the **recipient Facebook Page ID**:

- If the Page ID matches the **care_connect assistant page** → route to
  `Provider::OperationAgent` (staff-facing operations assistant).
- If the Page ID matches an **organization's own Facebook Page**
  (`Contact::FacebookPage`) → route to the customer-facing scheduling agent.

`Contact::Messenger` (STI subtype of `Contact::Record`) wraps the Messenger sender
and provides the messaging primitives: `reply`, `typing_on`, `typing_off`,
`mark_seen`, `set_persistent_menu`. The persistent menu allows users to switch
between assistant modes (e.g. `business_operation`, `professional_management`)
without typing a command.

Anonymous users (no linked `Account`) are handled by routing to
`Account::SignUpAgent` until their Messenger identity is linked to an account.

## Consequences

**Positive**
- Zero client installation — users interact via an app already on their phone.
- Facebook handles push notifications, message delivery guarantees, and read receipts.
- Messenger's persistent menu and quick replies provide structured UX affordances
  without building a custom UI.
- One webhook handles multiple organizations' pages via the recipient page routing.

**Negative / Trade-offs**
- The application is dependent on Facebook's platform policies, API stability, and
  approval process for Messenger permissions.
- Webhook verification and page access token management add operational complexity.
  Tokens are stored per `Contact::FacebookPage` record.
- Rich media (images, file uploads, forms) are constrained by Messenger's template
  and attachment API rather than a fully custom UI.
- Local development requires `ngrok` (or equivalent) to expose the webhook endpoint
  to Facebook's servers.
