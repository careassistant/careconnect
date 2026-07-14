import dayjs from "dayjs";
import { Button } from "@/components/catalyst/button";
import { Badge } from "@/components/catalyst/badge";
import { useCustomerInvoices } from "./useCustomerInvoices";

type Props = { customerId: string };

export function CustomerInvoiceList({ customerId }: Props) {
  const {
    data,
    isLoading,
    error,
    fetchNextPage,
    hasNextPage,
    isFetchingNextPage,
  } = useCustomerInvoices(customerId);

  const invoices = data?.pages.flat() ?? [];

  if (isLoading) {
    return <p className="text-sm text-zinc-500 py-4">Loading…</p>;
  }

  if (error) {
    return (
      <p className="text-sm text-red-500 py-4">Failed to load invoices.</p>
    );
  }

  if (invoices.length === 0) {
    return <p className="text-sm text-zinc-500 py-4">No invoices yet.</p>;
  }

  return (
    <div className="space-y-3">
      <ul className="space-y-2">
        {invoices.map((invoice) => (
          <li
            key={invoice.id}
            className="flex items-center justify-between text-sm"
          >
            <span className="font-mono text-zinc-400">
              {invoice.receipt_number}
            </span>
            <span>{dayjs(invoice.created_at).format("MMM D, YYYY")}</span>
            <span>{(invoice.total.cents / 100).toFixed(2)}</span>
            <Badge color={invoice.status === "paid" ? "green" : "zinc"}>
              {invoice.status}
            </Badge>
          </li>
        ))}
      </ul>
      {hasNextPage && (
        <Button
          outline
          onClick={() => fetchNextPage()}
          disabled={isFetchingNextPage}
        >
          {isFetchingNextPage ? "Loading…" : "Load more"}
        </Button>
      )}
    </div>
  );
}
