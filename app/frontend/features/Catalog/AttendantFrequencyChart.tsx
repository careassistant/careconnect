import {
  BarChart,
  Bar,
  XAxis,
  YAxis,
  Tooltip,
  ResponsiveContainer,
} from "recharts";
import type { CatalogReport } from "./useCatalog";

type Props = {
  frequency: CatalogReport["attendant_frequency"] | undefined;
  isLoading: boolean;
};

export function AttendantFrequencyChart({ frequency, isLoading }: Props) {
  if (isLoading) {
    return (
      <div className="rounded-2xl px-4 py-6 cc-input-pill animate-spin-border-success-shimmering h-48" />
    );
  }

  if (!frequency || frequency.length === 0) {
    return (
      <div
        className="rounded-2xl px-4 py-6 cc-input-pill flex items-center justify-center h-48"
        style={{ color: "var(--cc-text-muted, #9ca3af)" }}
      >
        <span className="text-sm">No orders for this period</span>
      </div>
    );
  }

  return (
    <div className="rounded-2xl px-4 py-4 cc-input-pill">
      <h3
        className="text-sm font-semibold mb-4"
        style={{ color: "var(--cc-text)" }}
      >
        Provider Frequency
      </h3>
      <ResponsiveContainer
        width="100%"
        height={Math.max(160, frequency.length * 40)}
      >
        <BarChart
          layout="vertical"
          data={frequency}
          margin={{ top: 4, right: 16, left: 8, bottom: 0 }}
        >
          <XAxis type="number" tick={{ fontSize: 11 }} allowDecimals={false} />
          <YAxis
            type="category"
            dataKey="name"
            width={120}
            tick={{ fontSize: 11 }}
          />
          <Tooltip />
          <Bar
            dataKey="count"
            name="Orders"
            fill="#6366f1"
            radius={[0, 4, 4, 0]}
          />
        </BarChart>
      </ResponsiveContainer>
    </div>
  );
}
