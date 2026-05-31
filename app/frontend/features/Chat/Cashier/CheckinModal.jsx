import { useState } from "react";
import {
  Dialog,
  DialogTitle,
  DialogDescription,
  DialogBody,
  DialogActions,
} from "@/components/catalyst/dialog";
import { Field, Label } from "@/components/catalyst/fieldset";
import { Input } from "@/components/catalyst/input";
import { Button } from "@/components/catalyst/button";

export function CheckinModal({ open, currency, onCheckin }) {
  const [amount, setAmount] = useState("");
  const valid =
    amount !== "" && !Number.isNaN(Number(amount)) && Number(amount) >= 0;

  return (
    <Dialog open={open} onClose={() => {}} size="sm">
      <DialogTitle>🔓 Start your day</DialogTitle>
      <DialogDescription>
        Count your opening cash float to open the register.
      </DialogDescription>
      <DialogBody>
        <Field>
          <Label>Opening cash float ({currency})</Label>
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
      </DialogBody>
      <DialogActions>
        <Button
          disabled={!valid}
          onClick={() => onCheckin(Math.round(Number(amount) * 100))}
        >
          Check In
        </Button>
      </DialogActions>
    </Dialog>
  );
}
