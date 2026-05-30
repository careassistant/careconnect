export function DeltaBadge({ value }) {
  if (value == null) return <span className="text-zinc-400">–</span>;
  if (value > 0) return <span className="text-green-600 dark:text-green-400">↑ {value}%</span>;
  if (value < 0) return <span className="text-red-600 dark:text-red-400">↓ {Math.abs(value)}%</span>;
  return <span className="text-zinc-400">– 0%</span>;
}
