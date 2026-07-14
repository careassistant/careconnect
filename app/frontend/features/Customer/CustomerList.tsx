import { useState } from "react";
import { Link } from "react-router-dom";
import { Button } from "@/components/catalyst/button";
import { Input } from "@/components/catalyst/input";
import { Heading } from "@/components/catalyst/heading";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/catalyst/table";
import { Badge } from "@/components/catalyst/badge";
import { useCustomerList, type CustomerScope } from "./useCustomer";

const TABS: { label: string; value: CustomerScope }[] = [
  { label: "Identified", value: "identified" },
  { label: "Anonymous", value: "anonymous" },
  { label: "All", value: "all" },
];

export function CustomerList() {
  const [scope, setScope] = useState<CustomerScope>("identified");
  const [q, setQ] = useState("");
  const {
    data: customers = [],
    isLoading,
    error,
  } = useCustomerList(scope, q || undefined);

  return (
    <div className="mx-auto max-w-4xl px-4 py-8 space-y-6">
      <div className="flex items-center justify-between">
        <Heading>Customers</Heading>
        <Button href="/customers/new">+ New Customer</Button>
      </div>

      <div className="flex items-center gap-1 p-1 rounded-xl bg-zinc-100 dark:bg-zinc-800 w-fit">
        {TABS.map(({ label, value }) => (
          <button
            key={value}
            type="button"
            onClick={() => setScope(value)}
            className="px-4 py-1.5 rounded-lg text-sm font-medium transition"
            style={
              scope === value
                ? {
                    background: "var(--cc-accent)",
                    color: "var(--cc-accent-text)",
                  }
                : { color: "var(--cc-text)" }
            }
          >
            {label}
          </button>
        ))}
      </div>

      <Input
        placeholder="Search by name…"
        value={q}
        onChange={(e) => setQ(e.target.value)}
      />

      {isLoading && (
        <p className="text-sm text-zinc-500 py-8 text-center">Loading…</p>
      )}
      {error && (
        <p className="text-sm text-red-500 py-8 text-center">
          Failed to load customers.
        </p>
      )}
      {!isLoading && !error && customers.length === 0 && (
        <p className="text-sm text-zinc-500 py-8 text-center">
          No customers found.
        </p>
      )}
      {!isLoading && !error && customers.length > 0 && (
        <Table>
          <TableHead>
            <TableRow>
              <TableHeader>Code</TableHeader>
              <TableHeader>Name</TableHeader>
              <TableHeader>Contact</TableHeader>
              <TableHeader>
                <span className="sr-only">Actions</span>
              </TableHeader>
            </TableRow>
          </TableHead>
          <TableBody>
            {customers.map((customer) => (
              <TableRow
                key={customer.id}
                href={
                  !customer.identified
                    ? `/customers/${customer.id}/edit`
                    : undefined
                }
              >
                <TableCell className="text-zinc-400 text-sm font-mono">
                  {customer.code}
                </TableCell>
                <TableCell className="font-medium">
                  {customer.identified ? (
                    <Link
                      to={`/customers/${customer.id}`}
                      className="hover:underline"
                      style={{ color: "var(--cc-accent)" }}
                    >
                      {customer.name}
                    </Link>
                  ) : (
                    customer.name
                  )}
                </TableCell>
                <TableCell>
                  {customer.email || customer.msisdn || (
                    <Badge color="zinc">Anonymous</Badge>
                  )}
                </TableCell>
                <TableCell className="text-right">
                  {customer.identified && (
                    <Button outline href={`/customers/${customer.id}/edit`}>
                      Edit
                    </Button>
                  )}
                </TableCell>
              </TableRow>
            ))}
          </TableBody>
        </Table>
      )}
    </div>
  );
}
