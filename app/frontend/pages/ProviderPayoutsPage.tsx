import { useState } from "react";
import { useParams } from "react-router-dom";
import { Button } from "@/components/catalyst/button";
import { Heading } from "@/components/catalyst/heading";
import { useProviderProfile } from "@/features/Provider/useProvider";
import { useProviderPayouts } from "@/features/Provider/Payouts/useProviderPayouts";
import { ProviderPayoutsSummary } from "@/features/Provider/Payouts/ProviderPayoutsSummary";
import { ProviderPayoutsHistory } from "@/features/Provider/Payouts/ProviderPayoutsHistory";
import { PayOutDialog } from "@/features/Provider/Payouts/PayOutDialog";
import { AddBalanceDialog } from "@/features/Provider/Payouts/AddBalanceDialog";
import { ManualCommissionList } from "@/features/Provider/Payouts/ManualCommissionList";

export function ProviderPayoutsPage() {
  const { id } = useParams<{ id: string }>();
  const [payOutOpen, setPayOutOpen] = useState(false);
  const [addBalanceOpen, setAddBalanceOpen] = useState(false);

  const { data: provider, isLoading: profileLoading } = useProviderProfile(id!);
  const { data, isLoading } = useProviderPayouts(id!);

  const outstanding = data?.summary.outstanding;
  const canPayOut = Boolean(outstanding && outstanding.cents > 0);

  return (
    <div className="mx-auto max-w-5xl px-4 py-8 space-y-6">
      <div className="flex items-start justify-between gap-4">
        <div>
          <Button plain href={`/providers/${id}`}>
            ‹ Back to dashboard
          </Button>
          {profileLoading ? (
            <div className="h-6 w-40 bg-zinc-200 dark:bg-zinc-700 rounded animate-pulse mt-2" />
          ) : (
            <Heading>{provider?.name}</Heading>
          )}
          {provider?.code && (
            <p className="text-sm text-zinc-500 font-mono mt-0.5">
              {provider.code} · Commission payouts
            </p>
          )}
        </div>
        <div className="flex shrink-0 gap-2">
          <Button outline onClick={() => setAddBalanceOpen(true)}>
            Add Balance
          </Button>
          <Button disabled={!canPayOut} onClick={() => setPayOutOpen(true)}>
            Pay Out
          </Button>
        </div>
      </div>

      <ProviderPayoutsSummary summary={data?.summary} isLoading={isLoading} />

      <div className="space-y-3">
        <h2
          className="text-sm font-semibold"
          style={{ color: "var(--cc-text)" }}
        >
          Unpaid commissions
        </h2>
        <ManualCommissionList
          id={id!}
          commissions={data?.unpaid_commissions ?? []}
          isLoading={isLoading}
        />
      </div>

      <div className="space-y-3">
        <h2
          className="text-sm font-semibold"
          style={{ color: "var(--cc-text)" }}
        >
          Payout history
        </h2>
        <ProviderPayoutsHistory
          id={id!}
          payouts={data?.payouts ?? []}
          isLoading={isLoading}
        />
      </div>

      <PayOutDialog
        id={id!}
        open={payOutOpen}
        onClose={() => setPayOutOpen(false)}
        outstanding={outstanding}
        unpaidCommissions={data?.unpaid_commissions ?? []}
      />

      <AddBalanceDialog
        id={id!}
        open={addBalanceOpen}
        onClose={() => setAddBalanceOpen(false)}
      />
    </div>
  );
}
