---
name: React Router DOM TextEncoder fix in Jest
description: Components importing react-router-dom trigger TextEncoder ReferenceError in jsdom; fix by mocking the module in the test file
type: reference
---

When a component under test imports from `react-router-dom` (e.g. uses `useParams`, `useNavigate`), jsdom throws `ReferenceError: TextEncoder is not defined` and the entire test suite fails to run.

Fix: add a `jest.mock("react-router-dom", ...)` at the top of the test file, stubbing only the hooks the component uses:

```js
jest.mock("react-router-dom", () => ({
  useParams: jest.fn(() => ({ orderIds: undefined })),
  useNavigate: jest.fn(() => jest.fn()),
}))
const { useParams, useNavigate } = require("react-router-dom")
```

Then call `useParams.mockReturnValue(...)` per test to control route params.

This was applied to `CheckingOutOrdersDropup.test.jsx` and `OrderCheckoutPanel/__tests__/index.test.jsx`.
