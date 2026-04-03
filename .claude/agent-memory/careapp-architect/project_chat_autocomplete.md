---
name: Chat Autocomplete System Architecture
description: Four-file autocomplete system for the Chat feature — Lexical plugin, template state hook, matching engine, and context provider; wired to ActionCable broadcasts from backend
type: project
---

The Chat autocomplete system is documented at `doc/frontend/chat_autocomplete.md`.

**Why:** First documentation of any frontend feature in this codebase.

**Key facts:**
- `AutocompletePlugin` is a Lexical plugin, not a standalone React component. It registers keyboard commands at COMMAND_PRIORITY_HIGH.
- `useCommandTemplates` owns template state and lives in `Chat/index.jsx` (root), co-located with the ActionCable `received` handler — NOT inside `ChatBox`.
- `matchTemplateAt` is recursive. Slot option format for customers is `"Name QB-ID"` (name + Queue ID joined), not just the name.
- `ghost` vs `insertExtra` distinction is intentional: label shows the full remaining template, value only advances through the next separator.
- `AutocompleteContext` is currently written-to by nothing (no component calls `setSuggestions` today). It exists as an extension point.
- Backend data flow: `ChatChannel#subscribed` enqueues `SendAvailableServicesJob` and `SendCustomersTodayJob` → ActionCable broadcast → `received` handler in `Chat/index.jsx` → `setServices`/`setCustomers` → `commandTemplates` recomputed → prop to `ChatBox` → `AutocompletePlugin`.
- Tests live at `Box/__tests__/useCommandTemplates.test.js` and `Box/__tests__/index.test.jsx`.

**How to apply:** When extending autocomplete (new command templates, new slot types, new broadcast keys), the entry points are: `useCommandTemplates.js` for template definitions, `matchTemplateAt` in `useTemplateMatches.js` for new segment types, `Chat/index.jsx` `received` handler for new ActionCable keys.
