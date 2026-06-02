import { formatMoney } from "@/features/Chat/moneyUtils";
import type { ProviderEarnings } from "./useProviderEarnings";

function formatDuration(seconds: number | null) {
  if (seconds == null) return "–";
  const h = Math.floor(seconds / 3600);
  const m = Math.floor((seconds % 3600) / 60);
  return h > 0 ? `${h}h ${m}m` : `${m}m`;
}

function StatCard({
  title,
  count,
  countLabel,
  secondary,
  tertiary,
  isLoading,
}: {
  title: string;
  count: number | string;
  countLabel: string;
  secondary?: string;
  tertiary?: string;
  isLoading: boolean;
}) {
  const borderClass = isLoading
    ? "animate-spin-border-success-shimmering"
    : "cc-input-pill";

  return (
    <div className={`rounded-2xl px-4 py-4 ${borderClass}`}>
      <h3 className="text-sm font-semibold mb-3" style={{ color: "var(--cc-text)" }}>
        {title}
      </h3>
      <dl className="space-y-1 text-sm">
        <div className="flex items-baseline gap-2">
          <dd className="text-2xl font-bold">{isLoading ? "—" : count}</dd>
          <dt className="text-zinc-500 text-xs">{countLabel}</dt>
        </div>
        {secondary && (
          <div className="flex items-center gap-2">
            <dt className="text-zinc-500 w-10">Total</dt>
            <dd className="font-medium">{isLoading ? "—" : secondary}</dd>
          </div>
        )}
        {tertiary && (
          <div className="flex items-center gap-2">
            <dt className="text-zinc-500 w-10">Avg</dt>
            <dd className="font-medium">{isLoading ? "—" : tertiary}</dd>
          </div>
        )}
      </dl>
    </div>
  );
}

type Props = {
  data: ProviderEarnings | undefined;
  isLoading: boolean;
};

export function ProviderEarningsCards({ data, isLoading }: Props) {
  return (
    <div className="grid grid-cols-2 gap-4 sm:grid-cols-4">
      <StatCard
        title="Sessions"
        count={data?.sessions.count ?? 0}
        countLabel="sessions"
        secondary={formatDuration(data?.sessions.avg_duration_seconds ?? null)}
        isLoading={isLoading}
      />
      <StatCard
        title="Orders"
        count={data?.orders.count ?? 0}
        countLabel="orders"
        secondary={data ? formatMoney(data.orders.total) : undefined}
        tertiary={data ? formatMoney(data.orders.avg) : undefined}
        isLoading={isLoading}
      />
      <StatCard
        title="Invoices"
        count={data?.invoices.count ?? 0}
        countLabel="invoices"
        secondary={data ? formatMoney(data.invoices.total) : undefined}
        tertiary={data ? formatMoney(data.invoices.avg) : undefined}
        isLoading={isLoading}
      />
      <StatCard
        title="Commissions"
        count={data?.commissions.count ?? 0}
        countLabel="commissions"
        secondary={data ? formatMoney(data.commissions.total) : undefined}
        tertiary={data ? formatMoney(data.commissions.avg) : undefined}
        isLoading={isLoading}
      />
    </div>
  );
}
