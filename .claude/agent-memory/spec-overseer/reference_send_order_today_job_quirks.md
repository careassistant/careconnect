---
name: SendOrdersTodayJob — bugs resolved
description: History of filename/class mismatch and missing code column bugs in SendOrdersTodayJob — both fixed
type: reference
---

Both known issues with this job have been resolved:

1. **Filename/class name mismatch — FIXED**: Class is now `SendOrdersTodayJob` (plural) matching the filename `send_orders_today_job.rb`. The `Kernel.load` workaround in the spec has been removed. Zeitwerk autoloads the class normally.

2. **`:code` column removed — FIXED**: `json.extract!` no longer includes `:code`. Current fields are `:id, :receipt_number, :status, :total, :created_at, :completed_at, :cancelled_at`. The bug-documenting `NoMethodError` pending example has been replaced with positive assertions for `"id"` and a negative assertion that `"code"` is absent.
