import { useHoldState } from "./HoldStateContext";

const LABELS = { submit: "Sending", clear: "Clearing" };

export function HoldProgressBar() {
  const { active, progress } = useHoldState();
  if (active === "idle") return null;

  const percent = Math.min(Math.max(Math.round(progress * 100), 0), 100);
  const color = active === "clear" ? "var(--cc-danger)" : "var(--cc-accent)";

  return (
    <div
      role="progressbar"
      data-action={active}
      aria-label={LABELS[active]}
      aria-valuemin={0}
      aria-valuemax={100}
      aria-valuenow={percent}
      className="pointer-events-none absolute top-0 left-0 h-[2px] rounded-t-2xl transition-[width] duration-75 ease-linear"
      style={{ width: `${percent}%`, background: color }}
    />
  );
}
