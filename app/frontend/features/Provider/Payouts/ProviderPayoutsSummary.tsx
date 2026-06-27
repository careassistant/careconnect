import { formatMoney } from "@/features/Chat/moneyUtils";
import type { PayoutSummary } from "./useProviderPayouts";

function Card({ title, amount, caption, isLoading }: {
  title: string;
  amount: string;
  caption: string;
  isLoading: boolean;
}) {
  const borderClass = isLoading ? "animate-spin-border-success-shimmering" : "cc-input-pill";
  return (
    <div className={`rounded-2xl px-4 py-4 ${borderClass}`}>
      <h3 className="text-sm font-semibold mb-3" style={{ color: "var(--cc-text)" }}>{title}</h3>
      <p className="text-2xl font-bold">{isLoading ? "—" : amount}</p>
      <p className="text-zinc-500 text-xs mt-1">{isLoading ? "—" : caption}</p>
    </div>
  );
}

type Props = { summary: PayoutSummary | undefined; isLoading: boolean };

export function ProviderPayoutsSummary({ summary, isLoading }: Props) {
  return (
    <div className="grid grid-cols-1 gap-4 sm:grid-cols-3">
      <Card
        title="Total earned"
        amount={summary ? formatMoney(summary.total_earned) : "—"}
        caption={`${summary?.commissions_count ?? 0} commissions`}
        isLoading={isLoading}
      />
      <Card
        title="Paid out"
        amount={summary ? formatMoney(summary.paid_out) : "—"}
        caption={`${summary?.payouts_count ?? 0} payouts`}
        isLoading={isLoading}
      />
      <Card
        title="Outstanding"
        amount={summary ? formatMoney(summary.outstanding) : "—"}
        caption={
          summary?.oldest_unpaid_date
            ? `${summary.unpaid_count} unpaid · oldest ${summary.oldest_unpaid_date}`
            : "Nothing outstanding"
        }
        isLoading={isLoading}
      />
    </div>
  );
}
