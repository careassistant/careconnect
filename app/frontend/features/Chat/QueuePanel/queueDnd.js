export const UNASSIGNED = "__unassigned__";

export function groupKeyOf(booking) {
  return booking?.pro_code ?? UNASSIGNED;
}

// Decide the transfer payload when a row is dropped onto a provider group.
// Returns null for same-group drops (a no-op) or invalid input.
export function resolveDrop(booking, overGroupKey) {
  if (!booking || !overGroupKey) return null;

  const from = groupKeyOf(booking);
  if (from === overGroupKey) return null;

  return {
    queueId: booking.queue_id,
    customer_code: booking.customer_code,
    provider_code: overGroupKey === UNASSIGNED ? "generic" : overGroupKey,
  };
}
