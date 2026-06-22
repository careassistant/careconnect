import {
  BarChart,
  Bar,
  LineChart,
  Line,
  XAxis,
  YAxis,
  Tooltip,
  Legend,
  ResponsiveContainer,
} from "recharts";

// Palette reused across series; mirrors the provider earnings chart hues.
const COLORS = ["#6366f1", "#f59e0b", "#10b981", "#ef4444"];

function ChartTooltip({ active, payload, label }) {
  if (!active || !payload?.length) return null;
  return (
    <div className="rounded-lg bg-white px-2 py-1 text-xs shadow ring-1 ring-zinc-200 dark:bg-zinc-800 dark:ring-zinc-700">
      <div className="font-semibold text-zinc-700 dark:text-zinc-200">
        {label}
      </div>
      {payload.map((entry) => {
        const display = entry.payload?.[`${entry.dataKey}__display`];
        return (
          <div key={entry.dataKey} style={{ color: entry.color }}>
            {entry.dataKey}: {display ?? entry.value}
          </div>
        );
      })}
    </div>
  );
}

export function AnalyticsChart({ chart }) {
  if (!chart || !Array.isArray(chart.rows) || chart.rows.length === 0)
    return null;

  const { type, title, x_key = "x", series = [] } = chart;
  const isLine = type === "line";

  return (
    <div className="mt-3 rounded-xl bg-zinc-50 px-3 py-3 ring-1 ring-zinc-200 dark:bg-zinc-900/40 dark:ring-zinc-700">
      {title && (
        <h4 className="mb-2 text-xs font-semibold text-zinc-600 dark:text-zinc-300">
          {title}
        </h4>
      )}
      <ResponsiveContainer width="100%" height={200}>
        {isLine ? (
          <LineChart
            data={chart.rows}
            margin={{ top: 4, right: 12, left: 0, bottom: 0 }}
          >
            <XAxis dataKey={x_key} tick={{ fontSize: 11 }} />
            <YAxis tick={{ fontSize: 11 }} />
            <Tooltip content={<ChartTooltip />} />
            {series.length > 1 && <Legend />}
            {series.map((name, i) => (
              <Line
                key={name}
                type="monotone"
                dataKey={name}
                stroke={COLORS[i % COLORS.length]}
                strokeWidth={2}
                dot={false}
              />
            ))}
          </LineChart>
        ) : (
          <BarChart
            data={chart.rows}
            margin={{ top: 4, right: 12, left: 0, bottom: 0 }}
          >
            <XAxis dataKey={x_key} tick={{ fontSize: 11 }} />
            <YAxis tick={{ fontSize: 11 }} />
            <Tooltip content={<ChartTooltip />} />
            {series.length > 1 && <Legend />}
            {series.map((name, i) => (
              <Bar key={name} dataKey={name} fill={COLORS[i % COLORS.length]} />
            ))}
          </BarChart>
        )}
      </ResponsiveContainer>
    </div>
  );
}
