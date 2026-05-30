import { useState } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { SessionsStatCard } from "@/features/Dashboard/SessionsStatCard";
import { RevenueStatCard } from "@/features/Dashboard/RevenueStatCard";
import { RecentInvoicesTable } from "@/features/Dashboard/RecentInvoicesTable";

export function DashboardPage() {
  const [period, setPeriod] = useState("week");
  const queryClient = useQueryClient();

  function handleRefresh() {
    queryClient.invalidateQueries({ queryKey: ["dashboard"] });
  }

  return (
    <div className="mx-auto max-w-5xl px-4 py-8 space-y-6">
      <div className="flex items-center justify-between">
        <h1 className="text-xl font-semibold" style={{ color: "var(--cc-text)" }}>
          Dashboard
        </h1>
        <button
          onClick={handleRefresh}
          className="text-sm px-3 py-1.5 rounded-lg transition"
          style={{
            background: "var(--cc-accent)",
            color: "var(--cc-accent-text)",
          }}
        >
          ↻ Refresh
        </button>
      </div>
      <div className="grid grid-cols-1 gap-4 sm:grid-cols-2">
        <SessionsStatCard />
        <RevenueStatCard />
      </div>
      <RecentInvoicesTable period={period} onPeriodChange={setPeriod} />
    </div>
  );
}
