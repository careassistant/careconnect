import { useMemo, useState } from "react";
import { Dialog, DialogTitle, DialogBody, DialogActions } from "@/components/catalyst/dialog";
import { Button } from "@/components/catalyst/button";
import { Input } from "@/components/catalyst/input";
import { Select } from "@/components/catalyst/select";
import { formatMoney } from "@/features/Chat/moneyUtils";
import { useCreatePayout } from "./useCreatePayout";
import type { MoneyValue, UnpaidCommission } from "./useProviderPayouts";

type Props = {
  id: number | string;
  open: boolean;
  onClose: () => void;
  outstanding: MoneyValue | undefined;
  unpaidCommissions: UnpaidCommission[];
};

// Walks unpaid commissions oldest-first, mirroring the server allocation, for preview only.
function previewAllocation(unpaid: UnpaidCommission[], amountCents: number) {
  let left = amountCents;
  const rows: { code: string; date: string; cents: number; coverage: "full" | "partial" }[] = [];
  for (const c of unpaid) {
    if (left <= 0) break;
    const portion = Math.min(c.remaining.cents, left);
    rows.push({
      code: c.code,
      date: c.date,
      cents: portion,
      coverage: portion === c.remaining.cents ? "full" : "partial",
    });
    left -= portion;
  }
  return rows;
}

export function PayOutDialog({ id, open, onClose, outstanding, unpaidCommissions }: Props) {
  const maxCents = outstanding?.cents ?? 0;
  const [amount, setAmount] = useState("");
  const { mutate, isPending } = useCreatePayout(id);

  const amountCents = Math.round(parseFloat(amount || "0") * 100);
  const valid = amountCents > 0 && amountCents <= maxCents;
  const preview = useMemo(
    () => (valid ? previewAllocation(unpaidCommissions, amountCents) : []),
    [valid, unpaidCommissions, amountCents],
  );

  const currency = outstanding?.currency_iso ?? "PHP";

  function confirm() {
    mutate({ amount_cents: amountCents, method: "cash" }, {
      onSuccess: () => {
        setAmount("");
        onClose();
      },
    });
  }

  return (
    <Dialog open={open} onClose={onClose} size="md">
      <DialogTitle>Pay out commission</DialogTitle>
      <DialogBody className="space-y-4">
        <div className="flex justify-between text-sm">
          <span className="text-zinc-500">Outstanding</span>
          <span className="font-semibold">{outstanding ? formatMoney(outstanding) : "—"}</span>
        </div>

        <div className="space-y-1">
          <label className="text-sm font-medium" htmlFor="payout-amount">Amount to pay</label>
          <Input
            id="payout-amount"
            type="number"
            min="0"
            step="0.01"
            value={amount}
            onChange={(e) => setAmount(e.target.value)}
          />
          <Button plain onClick={() => setAmount((maxCents / 100).toFixed(2))}>
            Pay full outstanding
          </Button>
        </div>

        <div className="space-y-1">
          <label className="text-sm font-medium" htmlFor="payout-method">Payment method</label>
          <Select id="payout-method" defaultValue="cash">
            <option value="cash">Cash</option>
            <option value="transfer" disabled>Transfer (coming soon)</option>
          </Select>
        </div>

        {preview.length > 0 && (
          <div className="text-sm space-y-1">
            <p className="text-zinc-500">Allocated oldest-first:</p>
            <ul className="space-y-0.5">
              {preview.map((row) => (
                <li key={row.code} className="flex justify-between">
                  <span className="font-mono">{row.code} · {row.date}</span>
                  <span>
                    {formatMoney({ cents: row.cents, currency_iso: currency })} · {row.coverage}
                  </span>
                </li>
              ))}
            </ul>
          </div>
        )}
      </DialogBody>
      <DialogActions>
        <Button plain onClick={onClose}>Cancel</Button>
        <Button disabled={!valid || isPending} onClick={confirm}>Confirm</Button>
      </DialogActions>
    </Dialog>
  );
}
