import { ChartBarIcon } from "@heroicons/react/24/outline";
import { PanelShell } from "../PanelShell";

export function AnalyticsPanel() {
  return (
    <PanelShell title="Analytics">
      <div
        className="flex flex-col items-center justify-center h-full px-6 py-12 text-center"
        style={{ color: "var(--cc-panel-empty-text)" }}
      >
        <ChartBarIcon
          className="size-12 mb-3"
          style={{ color: "var(--cc-panel-header-text)" }}
        />
        <p
          className="text-base font-semibold"
          style={{ color: "var(--cc-panel-header-text)" }}
        >
          Coming soon
        </p>
        <p className="text-sm mt-2 max-w-xs">
          Revenue, queue wait times, and session throughput are on the roadmap.
        </p>
      </div>
    </PanelShell>
  );
}
