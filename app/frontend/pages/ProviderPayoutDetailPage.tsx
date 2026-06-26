import { useParams } from "react-router-dom";
import { Button } from "@/components/catalyst/button";
import { Heading } from "@/components/catalyst/heading";
import { Badge } from "@/components/catalyst/badge";
import { usePayoutDetail } from "@/features/Provider/Payouts/usePayoutDetail";
import { PayoutDetail } from "@/features/Provider/Payouts/PayoutDetail";

export function ProviderPayoutDetailPage() {
  const { id, receipt } = useParams<{ id: string; receipt: string }>();
  const { data, isLoading } = usePayoutDetail(id!, receipt!);

  return (
    <div className="mx-auto max-w-3xl px-4 py-8 space-y-6">
      <Button plain href={`/providers/${id}/payouts`}>‹ Back to payouts</Button>

      {isLoading || !data ? (
        <div className="h-6 w-48 bg-zinc-200 dark:bg-zinc-700 rounded animate-pulse" />
      ) : (
        <>
          <div className="flex items-center justify-between gap-4">
            <div>
              <Heading>Payout {data.receipt}</Heading>
              <p className="text-sm text-zinc-500 mt-0.5">
                {data.provider.name} · {data.provider.code} · {data.date.slice(0, 10)}
              </p>
            </div>
            <Badge color={data.status === "paid" ? "lime" : "amber"}>{data.status.replace("_", " ")}</Badge>
          </div>
          <PayoutDetail detail={data} />
        </>
      )}
    </div>
  );
}
