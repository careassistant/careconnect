import { useState } from "react";
import { Link } from "react-router-dom";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/catalyst/table";
import { Badge } from "@/components/catalyst/badge";
import {
  Dropdown,
  DropdownButton,
  DropdownDivider,
  DropdownItem,
  DropdownLabel,
  DropdownMenu,
} from "@/components/catalyst/dropdown";
import { Button } from "@/components/catalyst/button";
import { type ProviderProfile, useDeleteProvider } from "./useProvider";

type Props = {
  providers: ProviderProfile[];
};

export function ProviderList({ providers }: Props) {
  const deleteMutation = useDeleteProvider();
  const [deletingId, setDeletingId] = useState<number | null>(null);

  function handleDelete(provider: ProviderProfile) {
    if (!confirm(`Delete ${provider.name}? This cannot be undone.`)) return;
    setDeletingId(provider.id);
    deleteMutation.mutate(provider.id, {
      onSettled: () => setDeletingId(null),
    });
  }

  if (providers.length === 0) {
    return (
      <p className="text-sm text-zinc-500 py-8 text-center">
        No providers yet.
      </p>
    );
  }

  return (
    <Table>
      <TableHead>
        <TableRow>
          <TableHeader>Code</TableHeader>
          <TableHeader>Name</TableHeader>
          <TableHeader>Status</TableHeader>
          <TableHeader>
            <span className="sr-only">Actions</span>
          </TableHeader>
        </TableRow>
      </TableHead>
      <TableBody>
        {providers.map((provider) => (
          <TableRow key={provider.id}>
            <TableCell className="text-zinc-400 text-sm font-mono">
              {provider.code}
            </TableCell>
            <TableCell className="font-medium">
              <Link
                to={`/providers/${provider.id}`}
                className="hover:underline"
                style={{ color: "var(--cc-accent)" }}
              >
                {provider.name}
              </Link>
            </TableCell>
            <TableCell>
              <Badge color={provider.status === "active" ? "green" : "zinc"}>
                {provider.status ?? "—"}
              </Badge>
            </TableCell>
            <TableCell className="text-right space-x-2">
              <Button outline href={`/providers/${provider.id}/edit`}>
                Edit
              </Button>
              <Button href={`/providers/${provider.id}/payouts`}>
                Payouts
              </Button>
              {/* <Dropdown> */}
              {/*   <DropdownButton outline aria-label="More options"> */}
              {/*     ⋮ */}
              {/*   </DropdownButton> */}
              {/*   <DropdownMenu anchor="bottom end"> */}
              {/*     <DropdownItem href={`/providers/${provider.id}/working-hours`}> */}
              {/*       <DropdownLabel>Working Hours</DropdownLabel> */}
              {/*     </DropdownItem> */}
              {/*     <DropdownDivider /> */}
              {/*     <DropdownItem */}
              {/*       onClick={() => handleDelete(provider)} */}
              {/*       disabled={deletingId === provider.id} */}
              {/*     > */}
              {/*       <DropdownLabel className="text-red-600"> */}
              {/*         Delete */}
              {/*       </DropdownLabel> */}
              {/*     </DropdownItem> */}
              {/*   </DropdownMenu> */}
              {/* </Dropdown> */}
            </TableCell>
          </TableRow>
        ))}
      </TableBody>
    </Table>
  );
}
