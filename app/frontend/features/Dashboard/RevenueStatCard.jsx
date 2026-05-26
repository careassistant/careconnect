import { useInvoicesSummary } from "./useDashboard";
import { DeltaBadge } from "./DeltaBadge";
import { formatMoney } from "@/features/Chat/moneyUtils";

export function RevenueStatCard() {
  const { data, isLoading, isError, refetch } = useInvoicesSummary();

  const borderClass = isLoading
    ? "animate-spin-border-success-shimmering"
    : isError
    ? "animate-spin-border-red-shimmering"
    : "cc-input-pill";

  return (
    <div className={`rounded-2xl px-4 py-4 ${borderClass}`}>
      <h3 className="text-sm font-semibold mb-3" style={{ color: "var(--cc-text)" }}>
        Revenue Today
      </h3>
      {isError ? (
        <div className="text-sm" style={{ color: "var(--cc-danger)" }}>
          Failed to load revenue{" "}
          <button onClick={() => refetch()} className="underline">Retry</button>
        </div>
      ) : (
        <dl className="space-y-1 text-sm">
          <div className="flex items-center gap-2">
            <dt className="text-zinc-500 w-28">Today</dt>
            <dd className="font-medium">
              {isLoading ? "—" : formatMoney(data.today_revenue)}
            </dd>
          </div>
          <div className="flex items-center gap-2">
            <dt className="text-zinc-500 w-28">7-day avg</dt>
            <dd className="font-medium">
              {isLoading ? "—" : formatMoney(data.trailing_7day_avg)}
            </dd>
            {!isLoading && <DeltaBadge value={data.trailing_7day_delta_pct} />}
          </div>
          <div className="flex items-center gap-2">
            <dt className="text-zinc-500 w-28">Weekday avg</dt>
            <dd className="font-medium">
              {isLoading ? "—" : formatMoney(data.same_weekday_4week_avg)}
            </dd>
            {!isLoading && <DeltaBadge value={data.same_weekday_4week_delta_pct} />}
          </div>
        </dl>
      )}
    </div>
  );
}
