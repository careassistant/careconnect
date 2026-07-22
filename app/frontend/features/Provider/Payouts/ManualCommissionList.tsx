import { Button } from "@/components/catalyst/button";
import { formatMoney } from "@/features/Chat/moneyUtils";
import { useCancelManualCommission } from "./useCancelManualCommission";
import type { UnpaidCommission } from "./useProviderPayouts";

type Props = {
  id: number | string;
  commissions: UnpaidCommission[];
  isLoading: boolean;
};

export function ManualCommissionList({ id, commissions, isLoading }: Props) {
  const { mutate, isPending } = useCancelManualCommission(id);

  if (isLoading) {
    return (
      <div className="h-16 bg-zinc-200 dark:bg-zinc-700 rounded animate-pulse" />
    );
  }

  if (commissions.length === 0) {
    return <p className="text-sm text-zinc-500">No unpaid commissions.</p>;
  }

  return (
    <ul className="divide-y divide-zinc-200 dark:divide-zinc-700">
      {commissions.map((commission) => (
        <li
          key={commission.code}
          className="flex items-center justify-between gap-4 py-2"
        >
          <div className="min-w-0">
            <p className="text-sm font-mono">{commission.date}</p>
            {commission.note && (
              <p className="truncate text-sm text-zinc-500">
                {commission.note}
              </p>
            )}
          </div>
          <div className="flex shrink-0 items-center gap-3">
            <span className="text-sm font-semibold">
              {formatMoney(commission.remaining)}
            </span>
            {false && commission.manual && (
              <Button
                plain
                disabled={isPending}
                onClick={() => mutate({ commission_id: commission.code })}
              >
                Cancel entry
              </Button>
            )}
          </div>
        </li>
      ))}
    </ul>
  );
}
