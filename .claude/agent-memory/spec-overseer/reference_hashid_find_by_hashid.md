---
name: reference_hashid_find_by_hashid
description: Calendar::Event.find_by_hashid behavior — when it raises, returns nil, or returns an Array
metadata:
  type: reference
---

`Calendar::Event.find_by_hashid(value)` (defined in `HashID` concern):

- **Returns nil**: hashid decodes to empty decoded_ids (value is well-formed but encodes nothing).
- **Raises `ArgumentError` (via `Hashids::InputError < ArgumentError`)**: value contains characters outside the model's `CODE_CHARSET` (e.g., `"QINVALID"` — 'I' and 'A' are not in Calendar's charset `"BCdfGHjKlMNPRStVWXYZ1234567890"`).
- **Raises `ActiveRecord::RecordNotFound`**: hashid decodes to a valid-looking integer ID that no longer exists in the DB (triggers `find(id)` on a missing row).
- **Returns an Array**: called with an array of two or more valid hashids → `find([id1, id2])` returns `Array`.

`Assistant::Tools::StartQueuedSession#find_event` rescues both `ActiveRecord::RecordNotFound` and `ArgumentError`, and also checks `result.is_a?(Array) ? nil : result`. To cover all three branches in specs:

1. ArgumentError: pass `"QINVALID"` (has non-charset chars)
2. RecordNotFound: create a real event, capture its hashid, destroy it, then pass the hashid
3. Array: pass `[event1.hashid, event2.hashid]` as session_code
