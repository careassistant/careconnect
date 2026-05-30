import { useRecentInvoices } from "./useDashboard";
import { formatMoney } from "@/features/Chat/moneyUtils";

const PERIODS = [
  { label: "Last week", value: "week" },
  { label: "Last two weeks", value: "two_weeks" },
  { label: "Last month", value: "month" },
  { label: "Last quarter", value: "quarter" },
];

function formatDate(iso) {
  return new Date(iso).toLocaleDateString("en-PH", {
    month: "short",
    day: "numeric",
  });
}

export function RecentInvoicesTable({ period, onPeriodChange }) {
  const {
    data,
    isLoading,
    isError,
    refetch,
    hasNextPage,
    isFetchingNextPage,
    fetchNextPage,
  } = useRecentInvoices(period);

  const invoices = data?.pages.flatMap((p) => p) ?? [];

  const borderClass = isLoading
    ? "animate-spin-border-success-shimmering"
    : isError
    ? "animate-spin-border-red-shimmering"
    : "cc-input-pill";

  return (
    <div className={`rounded-2xl px-4 py-4 ${borderClass}`}>
      <div className="flex items-center justify-between mb-4">
        <h3 className="text-sm font-semibold" style={{ color: "var(--cc-text)" }}>
          Recent Invoices
        </h3>
        <select
          value={period}
          onChange={(e) => onPeriodChange(e.target.value)}
          className="text-sm rounded px-2 py-1 border border-zinc-200 dark:border-zinc-700 bg-transparent"
        >
          {PERIODS.map((p) => (
            <option key={p.value} value={p.value}>{p.label}</option>
          ))}
        </select>
      </div>

      {isError ? (
        <div className="text-sm" style={{ color: "var(--cc-danger)" }}>
          Failed to load invoices{" "}
          <button onClick={() => refetch()} className="underline">Retry</button>
        </div>
      ) : isLoading ? (
        <div className="space-y-2">
          {Array.from({ length: 5 }).map((_, i) => (
            <div
              key={i}
              className="h-8 rounded animate-pulse bg-zinc-200 dark:bg-zinc-700"
            />
          ))}
        </div>
      ) : invoices.length === 0 ? (
        <p className="text-sm text-zinc-400">No invoices found for this period.</p>
      ) : (
        <>
          <table className="w-full text-sm">
            <thead>
              <tr className="text-left text-zinc-500 border-b border-zinc-200 dark:border-zinc-700">
                <th className="pb-2 font-medium">Date</th>
                <th className="pb-2 font-medium">Receipt #</th>
                <th className="pb-2 font-medium">Customer</th>
                <th className="pb-2 font-medium text-right">Total</th>
                <th className="pb-2 font-medium text-center">Status</th>
              </tr>
            </thead>
            <tbody>
              {invoices.map((inv) => (
                <tr
                  key={inv.id}
                  className="border-b border-zinc-100 dark:border-zinc-800"
                >
                  <td className="py-2 text-zinc-500">{formatDate(inv.created_at)}</td>
                  <td className="py-2 font-mono text-xs">{inv.receipt_number}</td>
                  <td className="py-2">{inv.recipient?.name ?? "–"}</td>
                  <td className="py-2 text-right">{formatMoney(inv.total)}</td>
                  <td className="py-2 text-center">
                    <span className="text-xs px-2 py-0.5 rounded-full bg-green-100 text-green-700 dark:bg-green-900 dark:text-green-300">
                      {inv.status}
                    </span>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
          {hasNextPage && (
            <div className="mt-3 text-center">
              <button
                onClick={() => fetchNextPage()}
                disabled={isFetchingNextPage}
                className="text-sm text-zinc-500 hover:text-zinc-700 disabled:opacity-50"
              >
                {isFetchingNextPage ? "Loading…" : "Load more"}
              </button>
            </div>
          )}
        </>
      )}
    </div>
  );
}
