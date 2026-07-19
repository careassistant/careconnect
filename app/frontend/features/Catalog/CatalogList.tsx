import { Link } from "react-router-dom";
import { Badge } from "@/components/catalyst/badge";
import { Button } from "@/components/catalyst/button";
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
  kind: "services" | "products";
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
  return (
    <Badge color={status === "available" ? "green" : "zinc"}>{status}</Badge>
  );
}

// function MoreOptionsMenu({
//   item,
//   onDelete,
// }: {
//   item: CatalogItem;
//   onDelete: (id: number) => void;
// }) {
//   const [open, setOpen] = useState(false);
//
//   function handleDelete() {
//     setOpen(false);
//     if (!confirm(`Delete ${item.name}? This cannot be undone.`)) return;
//     onDelete(item.id);
//   }
//
//   return (
//     <div className="relative inline-block">
//       <Button outline aria-label="More options" onClick={() => setOpen((v) => !v)}>
//         ⋮
//       </Button>
//       {open && (
//         <div className="absolute right-0 z-10 mt-1 min-w-[120px] rounded-xl bg-white shadow-lg ring-1 ring-zinc-950/10 dark:bg-zinc-800 dark:ring-white/10">
//           <button
//             type="button"
//             onClick={handleDelete}
//             className="block w-full rounded-lg px-3.5 py-2.5 text-left text-sm text-red-600 hover:bg-zinc-100 dark:hover:bg-zinc-700"
//           >
//             Delete
//           </button>
//         </div>
//       )}
//     </div>
//   );
// }

export function CatalogList({ items, kind, isAdmin, onEdit, onDelete }: Props) {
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
            <TableCell className="font-medium">
              {isAdmin ? (
                <Link
                  to={`/catalogs/${kind}/${item.id}`}
                  className="hover:underline"
                  style={{ color: "var(--cc-accent)" }}
                >
                  {item.name}
                </Link>
              ) : (
                item.name
              )}
            </TableCell>
            <TableCell>{formatPrice(item.price_cents)}</TableCell>
            <TableCell>
              <StatusBadge status={item.status} />
            </TableCell>
            {isAdmin && (
              <TableCell className="text-right space-x-2">
                <Button outline onClick={() => onEdit(item.id)}>
                  Edit
                </Button>
                {/* <MoreOptionsMenu item={item} onDelete={onDelete} /> */}
              </TableCell>
            )}
          </TableRow>
        ))}
      </TableBody>
    </Table>
  );
}
