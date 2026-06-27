import { formatMoney } from "@/features/Chat/moneyUtils";
import { Badge } from "@/components/catalyst/badge";
import { DescriptionList, DescriptionTerm, DescriptionDetails } from "@/components/catalyst/description-list";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/catalyst/table";
import type { PayoutDetail as PayoutDetailData } from "./usePayoutDetail";

export function PayoutDetail({ detail }: { detail: PayoutDetailData }) {
  return (
    <div className="space-y-6">
      <DescriptionList>
        <DescriptionTerm>Amount</DescriptionTerm>
        <DescriptionDetails>{formatMoney(detail.amount)}</DescriptionDetails>
        <DescriptionTerm>Method</DescriptionTerm>
        <DescriptionDetails className="capitalize">{detail.method ?? "—"}</DescriptionDetails>
        <DescriptionTerm>Settled</DescriptionTerm>
        <DescriptionDetails>{detail.settled.length} commissions</DescriptionDetails>
      </DescriptionList>

      <div className="space-y-3">
        <h2 className="text-sm font-semibold" style={{ color: "var(--cc-text)" }}>Settled commissions</h2>
        <Table>
          <TableHead>
            <TableRow>
              <TableHeader>Commission</TableHeader>
              <TableHeader>Earned</TableHeader>
              <TableHeader>Allocated</TableHeader>
              <TableHeader>Coverage</TableHeader>
            </TableRow>
          </TableHead>
          <TableBody>
            {detail.settled.map((s) => (
              <TableRow key={s.commission_code}>
                <TableCell className="font-mono">{s.commission_code} · {s.date}</TableCell>
                <TableCell>{formatMoney(s.earned)}</TableCell>
                <TableCell>{formatMoney(s.allocated)}</TableCell>
                <TableCell>
                  <Badge color={s.coverage === "full" ? "lime" : "amber"}>{s.coverage}</Badge>
                </TableCell>
              </TableRow>
            ))}
          </TableBody>
        </Table>
      </div>
    </div>
  );
}
