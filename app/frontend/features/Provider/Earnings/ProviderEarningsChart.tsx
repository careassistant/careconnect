import dayjs from "dayjs";
import {
  ComposedChart,
  Bar,
  Line,
  XAxis,
  YAxis,
  Tooltip,
  Legend,
  ResponsiveContainer,
} from "recharts";
import type { ProviderEarnings } from "./useProviderEarnings";

function formatCommission(cents: number) {
  return (cents / 100).toFixed(2);
}

type Props = {
  daily: ProviderEarnings["daily"];
  isLoading: boolean;
};

export function ProviderEarningsChart({ daily, isLoading }: Props) {
  if (isLoading) {
    return (
      <div className="rounded-2xl px-4 py-6 cc-input-pill animate-spin-border-success-shimmering h-48" />
    );
  }

  if (!daily || daily.length === 0) {
    return (
      <div
        className="rounded-2xl px-4 py-6 cc-input-pill flex items-center justify-center h-48"
        style={{ color: "var(--cc-text-muted, #9ca3af)" }}
      >
        <span className="text-sm">No data for this period</span>
      </div>
    );
  }

  const chartData = daily.map((d) => ({
    date: dayjs(d.date).format("MMM D"),
    sessions: d.sessions,
    orders: d.orders,
    commission: Number(formatCommission(d.commission_cents)),
  }));

  return (
    <div className="rounded-2xl px-4 py-4 cc-input-pill">
      <h3 className="text-sm font-semibold mb-4" style={{ color: "var(--cc-text)" }}>
        Daily Breakdown
      </h3>
      <ResponsiveContainer width="100%" height={200}>
        <ComposedChart data={chartData} margin={{ top: 4, right: 16, left: 0, bottom: 0 }}>
          <XAxis dataKey="date" tick={{ fontSize: 11 }} />
          <YAxis yAxisId="left" tick={{ fontSize: 11 }} allowDecimals={false} />
          <YAxis yAxisId="right" orientation="right" tick={{ fontSize: 11 }} />
          <Tooltip />
          <Legend />
          <Bar yAxisId="left" dataKey="sessions" name="Sessions" fill="#6366f1" />
          <Bar yAxisId="left" dataKey="orders" name="Orders" fill="#f59e0b" />
          <Line
            yAxisId="right"
            type="monotone"
            dataKey="commission"
            name="Commission"
            stroke="#10b981"
            strokeWidth={2}
            dot={false}
          />
        </ComposedChart>
      </ResponsiveContainer>
    </div>
  );
}
