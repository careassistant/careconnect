import { formatMoney } from "@/features/Chat/moneyUtils";
import { Badge } from "@/components/catalyst/badge";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/catalyst/table";
import type { PayoutRow } from "./useProviderPayouts";

const STATUS_COLOR: Record<string, "lime" | "amber" | "zinc"> = {
  paid: "lime",
  partially_paid: "amber",
};

type Props = { id: number | string; payouts: PayoutRow[]; isLoading: boolean };

export function ProviderPayoutsHistory({ id, payouts, isLoading }: Props) {
  if (isLoading) {
    return <div className="rounded-2xl px-4 py-6 cc-input-pill animate-spin-border-success-shimmering h-32" />;
  }

  if (payouts.length === 0) {
    return (
      <div className="rounded-2xl px-4 py-6 cc-input-pill text-sm text-zinc-500">No payouts yet.</div>
    );
  }

  return (
    <Table>
      <TableHead>
        <TableRow>
          <TableHeader>Date</TableHeader>
          <TableHeader>Receipt</TableHeader>
          <TableHeader>Amount</TableHeader>
          <TableHeader>Settled</TableHeader>
          <TableHeader>Status</TableHeader>
        </TableRow>
      </TableHead>
      <TableBody>
        {payouts.map((p) => (
          <TableRow key={p.hashid} href={`/providers/${id}/payouts/${p.hashid}`}>
            <TableCell>{p.date.slice(0, 10)}</TableCell>
            <TableCell className="font-mono">{p.receipt}</TableCell>
            <TableCell>{formatMoney(p.amount)}</TableCell>
            <TableCell>{p.settled_count} commissions</TableCell>
            <TableCell>
              <Badge color={STATUS_COLOR[p.status] ?? "zinc"}>{p.status.replace("_", " ")}</Badge>
            </TableCell>
          </TableRow>
        ))}
      </TableBody>
    </Table>
  );
}
