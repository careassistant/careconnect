import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { useCareApp } from "../CareAppContext";
import { formatMoney } from "../moneyUtils";
import { CheckoutModal } from "@/features/Chat/Cashier/CheckoutModal";
import { MessageTime } from "@/features/Chat/Conversation/MessageTime";
import { Button } from "@/components/catalyst/button";
import { Divider } from "@/components/catalyst/divider";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/catalyst/table";

function csrfToken() {
  return document.querySelector('meta[name="csrf-token"]')?.content;
}

async function fetchCashierInvoices() {
  const res = await fetch("/api/invoices?current_cashier=1&period=month&per_page=1000", {
    headers: { Accept: "application/json", "X-CSRF-Token": csrfToken() },
    credentials: "same-origin",
  });
  if (!res.ok) throw new Error(`Failed to load invoices: ${res.status}`);
  return res.json();
}

export function CashierSummary() {
  const { cashier, orders, currency, invoices, perform } = useCareApp();
  const [showCheckout, setShowCheckout] = useState(false);

  const { data: invoiceList = [] } = useQuery({
    queryKey: ["cashier-invoices", orders, invoices],
    queryFn: fetchCashierInvoices,
    enabled: !!cashier,
  });

  if (!cashier) return null;

  function handleCheckout(closing_cash_cents) {
    perform("checkout", { closing_cash_cents });
    setShowCheckout(false);
  }

  return (
    <div className="flex flex-col h-full">
      <div className="px-4 py-4">
        <p className="font-mono text-xs tracking-widest uppercase text-[var(--cc-panel-header-text)] mb-1">
          Today's Income
        </p>
        <p className="font-mono text-2xl font-semibold text-[var(--cc-input-text)]">
          {
            formatMoney(
              {
                cents: invoiceList.reduce((sum, inv) => sum + (inv.total.cents ?? 0), 0),
                currency_iso: currency
              }
            )
          }
        </p>
      </div>

      <Divider />

      <div className="flex-1 overflow-y-auto">
        {invoiceList.length === 0 ? (
          <div
            className="flex items-center justify-center py-12 text-sm"
            style={{ color: "var(--cc-panel-empty-text)" }}
          >
            No invoices yet
          </div>
        ) : (
          <Table dense>
            <TableHead>
              <TableRow>
                <TableHeader>Receipt #</TableHeader>
                <TableHeader>Customer</TableHeader>
                <TableHeader>Created</TableHeader>
                <TableHeader className="text-right">Total</TableHeader>
              </TableRow>
            </TableHead>
            <TableBody>
              {invoiceList.map((inv) => (
                <TableRow
                  key={inv.id}
                  title={inv.receipt_number}
                >
                  <TableCell className="font-mono text-xs">
                    {inv.receipt_number}
                  </TableCell>
                  <TableCell>{inv.recipient?.name ?? "—"}</TableCell>
                  <TableCell>
                    {inv.created_at ? (
                      <MessageTime
                        time={inv.created_at}
                        className="mt-0 cursor-pointer whitespace-nowrap"
                      />
                    ) : (
                      "—"
                    )}
                  </TableCell>
                  <TableCell className="text-right tabular-nums">
                    {formatMoney(inv.total)}
                  </TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        )}
      </div>

      <div
        className="px-4 py-3 border-t"
        style={{ borderColor: "var(--cc-panel-divider)" }}
      >
        <Button
          className="w-full bg-[var(--cc-accent)] text-[var(--cc-accent-text)] hover:bg-[var(--cc-accent-hover)]"
          onClick={() => setShowCheckout(true)}
        >
          Close your day
        </Button>
      </div>

      {showCheckout && (
        <CheckoutModal
          cashier={cashier}
          onCheckout={handleCheckout}
          onDismiss={() => setShowCheckout(false)}
        />
      )}
    </div>
  );
}
