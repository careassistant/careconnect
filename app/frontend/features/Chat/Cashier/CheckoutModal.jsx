import { useState } from "react";
import {
  Dialog,
  DialogTitle,
  DialogBody,
  DialogActions,
} from "@/components/catalyst/dialog";
import { Field, Label } from "@/components/catalyst/fieldset";
import { Input } from "@/components/catalyst/input";
import { Button } from "@/components/catalyst/button";
import { formatMoney } from "@/features/Chat/moneyUtils";

export function CheckoutModal({ cashier, onCheckout, onDismiss }) {
  const [amount, setAmount] = useState("");
  const currencyIso = cashier.opening_cash.currency_iso;
  const expectedCents =
    cashier.opening_cash.cents + cashier.invoices_total.cents;
  const valid =
    amount !== "" && !Number.isNaN(Number(amount)) && Number(amount) >= 0;
  const countedCents = valid ? Math.round(Number(amount) * 100) : null;
  const varianceCents =
    countedCents === null ? null : countedCents - expectedCents;

  const money = (cents) => formatMoney({ cents, currency_iso: currencyIso });

  return (
    <Dialog open onClose={onDismiss} size="sm">
      <DialogTitle>Close your day</DialogTitle>
      <DialogBody className="space-y-2">
        <div className="flex justify-between">
          <span>Opening float</span>
          <span>{formatMoney(cashier.opening_cash)}</span>
        </div>
        {/* <div className="flex justify-between"> */}
        {/*   <span>Invoices total</span> */}
        {/*   <span>{formatMoney(cashier.invoices_total)}</span> */}
        {/* </div> */}
        <div className="flex justify-between font-semibold">
          <span>Expected drawer</span>
          <span>{money(expectedCents)}</span>
        </div>
        <Field className="pt-2">
          <Label>Counted closing cash</Label>
          <Input
            autoFocus
            type="number"
            inputMode="decimal"
            min="0"
            value={amount}
            onChange={(e) => setAmount(e.target.value)}
            placeholder="0.00"
          />
        </Field>
        <div className="flex justify-between">
          <span>Variance</span>
          <span>{varianceCents === null ? "—" : money(varianceCents)}</span>
        </div>
      </DialogBody>
      <DialogActions>
        <Button plain onClick={onDismiss}>
          Cancel
        </Button>
        <Button disabled={!valid} onClick={() => onCheckout(countedCents)}>
          Check Out
        </Button>
      </DialogActions>
    </Dialog>
  );
}
