import { useState } from "react";
import { useParams } from "react-router-dom";
import { Heading } from "@/components/catalyst/heading";
import { Link } from "@/components/catalyst/link";
import { Button } from "@/components/catalyst/button";
import { WorkingHourList } from "@/features/Staff/WorkingHours/WorkingHourList";
import { WorkingHourForm } from "@/features/Staff/WorkingHours/WorkingHourForm";
import {
  useWorkingHours,
  type WorkingHour,
} from "@/features/Staff/WorkingHours/useWorkingHours";
import { useStaffMember } from "@/features/Staff/useStaff";

export function WorkingHoursPage() {
  const { id } = useParams<{ id: string }>();
  const staffId = id!;

  const { data: staff } = useStaffMember(staffId);
  const { data: workingHours = [], isLoading } = useWorkingHours(staffId);

  const [showForm, setShowForm] = useState(false);
  const [editingSlot, setEditingSlot] = useState<WorkingHour | null>(null);

  function openAdd() {
    setEditingSlot(null);
    setShowForm(true);
  }

  function openEdit(wh: WorkingHour) {
    setEditingSlot(wh);
    setShowForm(true);
  }

  function closeForm() {
    setShowForm(false);
    setEditingSlot(null);
  }

  return (
    <div className="mx-auto max-w-2xl px-4 py-8 space-y-6">
      <div>
        <Link
          href={`/staff/${staffId}/edit`}
          className="text-sm text-zinc-500 hover:text-zinc-900"
        >
          ← {staff?.name ?? "Staff"} ({staff?.code})
        </Link>
        <div className="flex items-center justify-between mt-2">
          <Heading>Working Hours</Heading>
          <Button onClick={openAdd}>+ Add Slot</Button>
        </div>
      </div>

      {showForm && (
        <WorkingHourForm
          staffId={staffId}
          showSlots={true}
          showTimezone={false}
          workingHour={editingSlot}
          onSave={closeForm}
          onCancel={closeForm}
        />
      )}

      {isLoading ? (
        <p className="text-sm text-zinc-500 text-center py-8">Loading…</p>
      ) : (
        <WorkingHourList
          staffId={staffId}
          workingHours={workingHours}
          showSlots={true}
          onEdit={openEdit}
        />
      )}
    </div>
  );
}
