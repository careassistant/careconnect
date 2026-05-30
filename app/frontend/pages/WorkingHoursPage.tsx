import { useState } from "react";
import { useParams } from "react-router-dom";
import { Heading } from "@/components/catalyst/heading";
import { Link } from "@/components/catalyst/link";
import { Button } from "@/components/catalyst/button";
import { WorkingHourList } from "@/features/Provider/WorkingHours/WorkingHourList";
import { WorkingHourForm } from "@/features/Provider/WorkingHours/WorkingHourForm";
import {
  useWorkingHours,
  type WorkingHour,
} from "@/features/Provider/WorkingHours/useWorkingHours";
import { useProviderProfile } from "@/features/Provider/useProvider";

export function WorkingHoursPage() {
  const { id } = useParams<{ id: string }>();
  const providerId = id!;

  const { data: provider } = useProviderProfile(providerId);
  const { data: workingHours = [], isLoading } = useWorkingHours(providerId);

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
          href={`/providers/${providerId}/edit`}
          className="text-sm text-zinc-500 hover:text-zinc-900"
        >
          ← {provider?.name ?? "Provider"} ({provider?.code})
        </Link>
        <div className="flex items-center justify-between mt-2">
          <Heading>Working Hours</Heading>
          <Button onClick={openAdd}>+ Add Slot</Button>
        </div>
      </div>

      {showForm && (
        <WorkingHourForm
          providerId={providerId}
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
          providerId={providerId}
          workingHours={workingHours}
          showSlots={true}
          onEdit={openEdit}
        />
      )}
    </div>
  );
}
