import { useSessionsSummary } from "./useDashboard";
import { DeltaBadge } from "./DeltaBadge";

function formatDuration(seconds) {
  if (seconds == null) return "–";
  const h = Math.floor(seconds / 3600);
  const m = Math.floor((seconds % 3600) / 60);
  return h > 0 ? `${h}h ${m}m` : `${m}m`;
}

export function SessionsStatCard() {
  const { data, isLoading, isError, refetch } = useSessionsSummary();

  const borderClass = isLoading
    ? "animate-spin-border-success-shimmering"
    : isError
    ? "animate-spin-border-red-shimmering"
    : "cc-input-pill";

  return (
    <div className={`rounded-2xl px-4 py-4 ${borderClass}`}>
      <h3 className="text-sm font-semibold mb-3" style={{ color: "var(--cc-text)" }}>
        Sessions Today
      </h3>
      {isError ? (
        <div className="text-sm" style={{ color: "var(--cc-danger)" }}>
          Failed to load sessions{" "}
          <button onClick={() => refetch()} className="underline">Retry</button>
        </div>
      ) : (
        <dl className="space-y-1 text-sm">
          <div className="flex items-center gap-2">
            <dt className="text-zinc-500 w-28">Completed</dt>
            <dd className="font-medium">{isLoading ? "—" : data.today_occurred}</dd>
          </div>
          <div className="flex items-center gap-2">
            <dt className="text-zinc-500 w-28">Cancelled</dt>
            <dd className="font-medium">{isLoading ? "—" : data.today_cancelled}</dd>
            {!isLoading && data.cancellation_ratio != null && (
              <dd className="text-zinc-400">{data.cancellation_ratio}% ratio</dd>
            )}
          </div>
          <div className="flex items-center gap-2">
            <dt className="text-zinc-500 w-28">Avg duration</dt>
            <dd className="font-medium">
              {isLoading ? "—" : formatDuration(data.avg_duration_seconds)}
            </dd>
          </div>
          <div className="flex items-center gap-2">
            <dt className="text-zinc-500 w-28">7-day avg</dt>
            <dd className="font-medium">
              {isLoading ? "—" : data.trailing_7day_avg_occurred}
            </dd>
            {!isLoading && <DeltaBadge value={data.trailing_7day_occurred_delta_pct} />}
          </div>
          <div className="flex items-center gap-2">
            <dt className="text-zinc-500 w-28">Weekday avg</dt>
            <dd className="font-medium">
              {isLoading ? "—" : data.same_weekday_4week_avg_occurred}
            </dd>
            {!isLoading && <DeltaBadge value={data.same_weekday_4week_occurred_delta_pct} />}
          </div>
        </dl>
      )}
    </div>
  );
}
