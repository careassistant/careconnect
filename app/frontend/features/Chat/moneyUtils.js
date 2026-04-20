export function formatMoney(total) {
  return new Intl.NumberFormat("en-PH", {
    style: "currency",
    currency: total.currency_iso,
    minimumFractionDigits: 2,
  }).format(total.cents / 100);
}
