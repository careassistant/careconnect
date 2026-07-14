import { useParams } from "react-router-dom";
import { Heading } from "@/components/catalyst/heading";
import { Link } from "@/components/catalyst/link";
import { Button } from "@/components/catalyst/button";
import { useCustomerProfile } from "@/features/Customer/useCustomer";
import { useCustomerSessionSummary } from "@/features/Customer/Sessions/useCustomerSessionSummary";
import { CustomerSessionChart } from "@/features/Customer/Sessions/CustomerSessionChart";
import { useCustomerBookings } from "@/features/Customer/Bookings/useCustomerBookings";
import { CustomerBookingsList } from "@/features/Customer/Bookings/CustomerBookingsList";
import { CustomerInvoiceList } from "@/features/Customer/Invoices/CustomerInvoiceList";

export function CustomerDetailPage() {
  const { id } = useParams<{ id: string }>();

  const { data: customer, isLoading: profileLoading } = useCustomerProfile(id!);
  const { data: sessionSummary, isLoading: sessionsLoading } =
    useCustomerSessionSummary(id!);
  const { data: bookings, isLoading: bookingsLoading } = useCustomerBookings(
    id!,
  );

  return (
    <div className="mx-auto max-w-4xl px-4 py-8 space-y-6">
      <div className="flex items-start justify-between gap-4">
        <div>
          <Link
            href="/customers"
            className="text-sm text-zinc-500 data-hover:text-zinc-950 dark:text-zinc-400 dark:data-hover:text-white"
          >
            ← Back to Customers
          </Link>
          {profileLoading ? (
            <div className="h-6 w-40 bg-zinc-200 dark:bg-zinc-700 rounded animate-pulse mt-2" />
          ) : (
            <Heading className="mt-2">
              {customer?.name} ({customer?.code})
            </Heading>
          )}
          {customer && (customer.email || customer.msisdn) && (
            <p className="text-sm text-zinc-500 mt-0.5">
              {[customer.email, customer.msisdn].filter(Boolean).join(" · ")}
            </p>
          )}
        </div>
        {customer?.identified && (
          <Button outline href={`/customers/${id}/edit`}>
            Edit
          </Button>
        )}
      </div>

      <CustomerSessionChart
        weeks={sessionSummary?.weeks}
        isLoading={sessionsLoading}
      />

      <div>
        <h3
          className="text-sm font-semibold mb-3"
          style={{ color: "var(--cc-text)" }}
        >
          Upcoming Bookings
        </h3>
        <CustomerBookingsList bookings={bookings} isLoading={bookingsLoading} />
      </div>

      <div>
        <h3
          className="text-sm font-semibold mb-3"
          style={{ color: "var(--cc-text)" }}
        >
          Invoices
        </h3>
        <CustomerInvoiceList customerId={id!} />
      </div>
    </div>
  );
}
