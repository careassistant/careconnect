import { useState } from "react";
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
import { type StaffMember, useDeleteStaff } from "./useStaff";

type Props = {
  staff: StaffMember[];
};

export function StaffList({ staff }: Props) {
  const deleteMutation = useDeleteStaff();
  const [deletingId, setDeletingId] = useState<number | null>(null);

  function handleDelete(member: StaffMember) {
    if (!confirm(`Delete ${member.name}? This cannot be undone.`)) return;
    setDeletingId(member.id);
    deleteMutation.mutate(member.id, {
      onSettled: () => setDeletingId(null),
    });
  }

  if (staff.length === 0) {
    return (
      <p className="text-sm text-zinc-500 py-8 text-center">
        No staff members yet.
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
        {staff.map((member) => (
          <TableRow key={member.id}>
            <TableCell className="text-zinc-400 text-sm font-mono">
              {member.code}
            </TableCell>
            <TableCell className="font-medium">{member.name}</TableCell>
            <TableCell>
              <Badge color={member.status === "active" ? "green" : "zinc"}>
                {member.status ?? "—"}
              </Badge>
            </TableCell>
            <TableCell className="text-right space-x-2">
              <Button outline href={`/staff/${member.id}/edit`}>
                Edit
              </Button>
              <Dropdown>
                <DropdownButton outline aria-label="More options">
                  ⋮
                </DropdownButton>
                <DropdownMenu anchor="bottom end">
                  <DropdownItem href={`/staff/${member.id}/working-hours`}>
                    <DropdownLabel>Working Hours</DropdownLabel>
                  </DropdownItem>
                  <DropdownDivider />
                  <DropdownItem
                    onClick={() => handleDelete(member)}
                    disabled={deletingId === member.id}
                  >
                    <DropdownLabel className="text-red-600">
                      Delete
                    </DropdownLabel>
                  </DropdownItem>
                </DropdownMenu>
              </Dropdown>
            </TableCell>
          </TableRow>
        ))}
      </TableBody>
    </Table>
  );
}
