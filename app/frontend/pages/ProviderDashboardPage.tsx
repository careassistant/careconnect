import { useState } from "react";
import { useParams } from "react-router-dom";
import { Button } from "@/components/catalyst/button";
import { Heading } from "@/components/catalyst/heading";
import { useProviderProfile } from "@/features/Provider/useProvider";
import { useProviderEarnings, type EarningsPeriod } from "@/features/Provider/Earnings/useProviderEarnings";
import { ProviderEarningsCards } from "@/features/Provider/Earnings/ProviderEarningsCards";
import { useProviderPayouts } from "@/features/Provider/Payouts/useProviderPayouts";
import { ProviderEarningsChart } from "@/features/Provider/Earnings/ProviderEarningsChart";

const PERIODS: { label: string; value: EarningsPeriod }[] = [
  { label: "Today", value: "today" },
  { label: "Week", value: "week" },
  { label: "Month", value: "month" },
];

export function ProviderDashboardPage() {
  const { id } = useParams<{ id: string }>();
  const [period, setPeriod] = useState<EarningsPeriod>("today");

  const { data: provider, isLoading: profileLoading } = useProviderProfile(id!);
  const { data: earnings, isLoading: earningsLoading } = useProviderEarnings(id!, period);
  const { data: payouts, isLoading: payoutsLoading } = useProviderPayouts(id!);

  return (
    <div className="mx-auto max-w-5xl px-4 py-8 space-y-6">
      <div className="flex items-start justify-between gap-4">
        <div>
          {profileLoading ? (
            <div className="h-6 w-40 bg-zinc-200 dark:bg-zinc-700 rounded animate-pulse" />
          ) : (
            <Heading>{provider?.name}</Heading>
          )}
          {provider?.code && (
            <p className="text-sm text-zinc-500 font-mono mt-0.5">{provider.code}</p>
          )}
        </div>
        <div className="flex items-center gap-2 shrink-0">
          <Button href={`/providers/${id}/working-hours`}>
            Working Hours
          </Button>
          <Button href={`/providers/${id}/payouts`}>
            Payouts
          </Button>
          <Button outline href={`/providers/${id}/edit`}>Edit</Button>
        </div>
      </div>

      <div className="flex items-center gap-1 p-1 rounded-xl bg-zinc-100 dark:bg-zinc-800 w-fit">
        {PERIODS.map(({ label, value }) => (
          <button
            key={value}
            onClick={() => setPeriod(value)}
            className="px-4 py-1.5 rounded-lg text-sm font-medium transition"
            style={
              period === value
                ? { background: "var(--cc-accent)", color: "var(--cc-accent-text)" }
                : { color: "var(--cc-text)" }
            }
          >
            {label}
          </button>
        ))}
      </div>

      <ProviderEarningsCards
        data={earnings}
        isLoading={earningsLoading}
        payoutSummary={payouts?.summary}
        payoutsLoading={payoutsLoading}
      />
      <ProviderEarningsChart daily={earnings?.daily ?? []} isLoading={earningsLoading} />
    </div>
  );
}
