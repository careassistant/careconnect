import { useState } from "react";
import { Button } from "@/components/catalyst/button";
import { Input } from "@/components/catalyst/input";
import { Heading } from "@/components/catalyst/heading";
import { StaffList } from "@/features/Staff/StaffList";
import { useStaffList } from "@/features/Staff/useStaff";

export function StaffPage() {
  const [q, setQ] = useState("");
  const { data: staff = [], isLoading, error } = useStaffList(q || undefined);

  return (
    <div className="mx-auto max-w-4xl px-4 py-8 space-y-6">
      <div className="flex items-center justify-between">
        <Heading>Staff</Heading>
        <Button href="/staff/new">+ New Staff</Button>
      </div>

      <Input
        placeholder="Search by name or code…"
        value={q}
        onChange={(e) => setQ(e.target.value)}
      />

      {isLoading && (
        <p className="text-sm text-zinc-500 py-8 text-center">Loading…</p>
      )}
      {error && (
        <p className="text-sm text-red-500 py-8 text-center">
          Failed to load staff.
        </p>
      )}
      {!isLoading && !error && <StaffList staff={staff} />}
    </div>
  );
}
