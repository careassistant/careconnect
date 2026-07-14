import dayjs from "dayjs";
import {
  Bar,
  BarChart,
  XAxis,
  YAxis,
  Tooltip,
  ResponsiveContainer,
} from "recharts";
import type { SessionWeek } from "./useCustomerSessionSummary";

type Props = {
  weeks: SessionWeek[] | undefined;
  isLoading: boolean;
};

export function CustomerSessionChart({ weeks, isLoading }: Props) {
  if (isLoading) {
    return (
      <div className="rounded-2xl px-4 py-6 cc-input-pill animate-spin-border-success-shimmering h-48" />
    );
  }

  if (!weeks || weeks.every((w) => w.count === 0)) {
    return (
      <div
        className="rounded-2xl px-4 py-6 cc-input-pill flex items-center justify-center h-48"
        style={{ color: "var(--cc-text-muted, #9ca3af)" }}
      >
        <span className="text-sm">No past sessions yet</span>
      </div>
    );
  }

  const chartData = weeks.map((w) => ({
    week: dayjs(w.week_start).format("MMM D"),
    sessions: w.count,
  }));

  return (
    <div className="rounded-2xl px-4 py-4 cc-input-pill">
      <h3
        className="text-sm font-semibold mb-4"
        style={{ color: "var(--cc-text)" }}
      >
        Session Frequency (last 12 weeks)
      </h3>
      <ResponsiveContainer width="100%" height={200}>
        <BarChart
          data={chartData}
          margin={{ top: 4, right: 16, left: 0, bottom: 0 }}
        >
          <XAxis dataKey="week" tick={{ fontSize: 11 }} />
          <YAxis tick={{ fontSize: 11 }} allowDecimals={false} />
          <Tooltip />
          <Bar dataKey="sessions" name="Sessions" fill="#6366f1" />
        </BarChart>
      </ResponsiveContainer>
    </div>
  );
}
