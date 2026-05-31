import { useState } from "react";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/catalyst/table";
import type { CatalogService, CatalogProduct } from "./useCatalog";

type CatalogItem = CatalogService | CatalogProduct;

type Props = {
  items: CatalogItem[];
  isAdmin: boolean;
  onEdit: (id: number) => void;
  onDelete: (id: number) => void;
};

function formatPrice(cents: number): string {
  return new Intl.NumberFormat("en-PH", {
    style: "currency",
    currency: "PHP",
  }).format(cents / 100);
}

function StatusBadge({ status }: { status: string }) {
  const color =
    status === "available"
      ? "bg-green-100 text-green-800 dark:bg-green-900 dark:text-green-200"
      : "bg-zinc-100 text-zinc-600 dark:bg-zinc-800 dark:text-zinc-400";
  return (
    <span className={`inline-flex items-center rounded-full px-2 py-0.5 text-xs font-medium ${color}`}>
      {status}
    </span>
  );
}

function MoreOptionsMenu({
  item,
  onDelete,
}: {
  item: CatalogItem;
  onDelete: (id: number) => void;
}) {
  const [open, setOpen] = useState(false);

  function handleDelete() {
    setOpen(false);
    if (!confirm(`Delete ${item.name}? This cannot be undone.`)) return;
    onDelete(item.id);
  }

  return (
    <div className="relative inline-block">
      <button
        type="button"
        aria-label="More options"
        onClick={() => setOpen((v) => !v)}
        className="inline-flex items-center justify-center rounded-md border border-zinc-300 bg-white px-2 py-1 text-sm text-zinc-700 hover:bg-zinc-50 dark:border-zinc-600 dark:bg-zinc-800 dark:text-zinc-200"
      >
        ⋮
      </button>
      {open && (
        <div className="absolute right-0 z-10 mt-1 min-w-[120px] rounded-xl bg-white shadow-lg ring-1 ring-zinc-950/10 dark:bg-zinc-800 dark:ring-white/10">
          <button
            type="button"
            onClick={handleDelete}
            className="block w-full rounded-lg px-3.5 py-2.5 text-left text-sm text-red-600 hover:bg-zinc-100 dark:hover:bg-zinc-700"
          >
            Delete
          </button>
        </div>
      )}
    </div>
  );
}

export function CatalogList({ items, isAdmin, onEdit, onDelete }: Props) {
  if (items.length === 0) {
    return (
      <p className="text-sm text-zinc-500 py-8 text-center">No items yet.</p>
    );
  }

  return (
    <Table>
      <TableHead>
        <TableRow>
          <TableHeader>Code</TableHeader>
          <TableHeader>Name</TableHeader>
          <TableHeader>Price</TableHeader>
          <TableHeader>Status</TableHeader>
          {isAdmin && (
            <TableHeader>
              <span className="sr-only">Actions</span>
            </TableHeader>
          )}
        </TableRow>
      </TableHead>
      <TableBody>
        {items.map((item) => (
          <TableRow key={item.id}>
            <TableCell className="text-zinc-400 text-sm font-mono">
              {item.code}
            </TableCell>
            <TableCell className="font-medium">{item.name}</TableCell>
            <TableCell>{formatPrice(item.price_cents)}</TableCell>
            <TableCell>
              <StatusBadge status={item.status} />
            </TableCell>
            {isAdmin && (
              <TableCell className="text-right space-x-2">
                <button
                  type="button"
                  onClick={() => onEdit(item.id)}
                  className="inline-flex items-center rounded-md border border-zinc-300 bg-white px-3 py-1.5 text-sm font-medium text-zinc-700 hover:bg-zinc-50 dark:border-zinc-600 dark:bg-zinc-800 dark:text-zinc-200"
                >
                  Edit
                </button>
                {/* <MoreOptionsMenu item={item} onDelete={onDelete} /> */}
              </TableCell>
            )}
          </TableRow>
        ))}
      </TableBody>
    </Table>
  );
}
