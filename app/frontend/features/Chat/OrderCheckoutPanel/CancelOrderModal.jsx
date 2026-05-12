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

export function CancelOrderModal({ order, onConfirm, onDismiss }) {
  const [reason, setReason] = useState("Cancelled at checkout");
  const [input, setInput] = useState("");
  const matches = input === order.receipt_number;

  return (
    <Dialog open onClose={onDismiss} size="sm">
      <DialogTitle>Cancel order?</DialogTitle>
      <DialogDescription>
        Removing the last item will cancel{" "}
        <strong>{order.receipt_number}</strong>. This cannot be undone.
      </DialogDescription>
      <DialogBody className="space-y-4">
        <Field>
          <Label>Reason</Label>
          <Input value={reason} onChange={(e) => setReason(e.target.value)} />
        </Field>
        <Field>
          <Label>Type the receipt number to confirm</Label>
          <Input
            autoFocus
            value={input}
            onChange={(e) => setInput(e.target.value)}
            placeholder={order.receipt_number}
            invalid={input.length > 0 && !matches}
          />
        </Field>
      </DialogBody>
      <DialogActions>
        <Button plain onClick={onDismiss}>
          Dismiss
        </Button>
        <Button
          color="red"
          disabled={!matches}
          onClick={() => onConfirm({ reason })}
        >
          Cancel order
        </Button>
      </DialogActions>
    </Dialog>
  );
}
