import { useParams, useNavigate, useSearchParams } from "react-router-dom";
import { useMutation } from "@tanstack/react-query";
import { PaymentStep } from "./PaymentStep";
import { PanelShell } from "../PanelShell";
import { useCareApp } from "../CareAppContext";

function csrfToken() {
  return document.querySelector('meta[name="csrf-token"]')?.content;
}

async function createInvoice(body) {
  const res = await fetch("/api/invoices", {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      Accept: "application/json",
      "X-CSRF-Token": csrfToken(),
    },
    credentials: "same-origin",
    body: JSON.stringify(body),
  });
  const data = await res.json();
  if (!res.ok) throw new Error(data.error ?? "Payment failed");
  return data;
}

export function OrderPaymentPanel() {
  const { orderIds } = useParams();
  const { setOrders } = useCareApp();
  const navigate = useNavigate();
  const [searchParams] = useSearchParams();

  const totalCents = parseInt(searchParams.get("total") ?? "0", 10);
  const currencyIso = searchParams.get("currency") ?? "PHP";
  const isMultiOrder = searchParams.get("multi") === "1";
  const autoRecipient = searchParams.get("recipient") ?? null;

  const { mutate, isPending, error } = useMutation({
    mutationFn: createInvoice,
    onSuccess: (invoice) => {
      setOrders((prev) =>
        prev.filter((o) => !orderIds.split(",").includes(String(o.id))),
      );
      navigate(`/invoice/${invoice.id}`);
    },
  });

  function handleConfirm({ method, tenderedCents, recipient }) {
    const body = {
      order_ids: orderIds.split(","),
      payment: { method, tendered_cents: tenderedCents },
    };
    if (recipient) body.recipient_name = recipient;
    mutate(body);
  }

  return (
    <PanelShell title="Payment">
      <PaymentStep
        totalCents={totalCents}
        currencyIso={currencyIso}
        isMultiOrder={isMultiOrder}
        autoRecipient={autoRecipient}
        isSubmitting={isPending}
        error={error?.message ?? null}
        onBack={() => navigate(`/checkout/${orderIds}`)}
        onConfirm={handleConfirm}
      />
    </PanelShell>
  );
}
