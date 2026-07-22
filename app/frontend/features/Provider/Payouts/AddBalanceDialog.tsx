import { useState } from "react";
import {
  Dialog,
  DialogTitle,
  DialogBody,
  DialogActions,
} from "@/components/catalyst/dialog";
import { Button } from "@/components/catalyst/button";
import { Input } from "@/components/catalyst/input";
import { useCreateManualCommission } from "./useCreateManualCommission";

type Props = {
  id: number | string;
  open: boolean;
  onClose: () => void;
};

function today() {
  return new Date().toISOString().slice(0, 10);
}

export function AddBalanceDialog({ id, open, onClose }: Props) {
  const [amount, setAmount] = useState("");
  const [earnedOn, setEarnedOn] = useState(today());
  const [note, setNote] = useState("");
  const { mutate, isPending } = useCreateManualCommission(id);

  const amountCents = Math.round(parseFloat(amount || "0") * 100);
  const valid = amountCents > 0 && earnedOn !== "" && earnedOn <= today();

  function confirm() {
    mutate(
      { amount_cents: amountCents, earned_on: earnedOn, note },
      {
        onSuccess: () => {
          setAmount("");
          setNote("");
          setEarnedOn(today());
          onClose();
        },
      },
    );
  }

  return (
    <Dialog open={open} onClose={onClose} size="md">
      <DialogTitle>Add carried-forward balance</DialogTitle>
      <DialogBody className="space-y-4">
        <p className="text-sm text-zinc-500">
          Record commission this provider earned before they were tracked here.
          It joins their outstanding balance and can be paid out normally.
        </p>

        <div className="space-y-1">
          <label className="text-sm font-medium" htmlFor="balance-amount">
            Amount
          </label>
          <Input
            id="balance-amount"
            type="number"
            min="0"
            step="0.01"
            value={amount}
            onChange={(e) => setAmount(e.target.value)}
          />
        </div>

        <div className="space-y-1">
          <label className="text-sm font-medium" htmlFor="balance-earned-on">
            Earned on
          </label>
          <Input
            id="balance-earned-on"
            type="date"
            max={today()}
            value={earnedOn}
            onChange={(e) => setEarnedOn(e.target.value)}
          />
        </div>

        <div className="space-y-1">
          <label className="text-sm font-medium" htmlFor="balance-note">
            Note
          </label>
          <Input
            id="balance-note"
            type="text"
            placeholder="e.g. May 2026 paper ledger"
            value={note}
            onChange={(e) => setNote(e.target.value)}
          />
        </div>
      </DialogBody>
      <DialogActions>
        <Button plain onClick={onClose}>
          Cancel
        </Button>
        <Button disabled={!valid || isPending} onClick={confirm}>
          Confirm
        </Button>
      </DialogActions>
    </Dialog>
  );
}
