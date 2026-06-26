import { useState } from "react";
import { useParams } from "react-router-dom";
import { Heading } from "@/components/catalyst/heading";
import { Button } from "@/components/catalyst/button";
import { Divider } from "@/components/catalyst/divider";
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

  const { data: provider, isLoading: profileLoading } = useProviderProfile(providerId);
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
      <div className="flex items-start justify-between gap-4">
        <div>
          <Button plain href={`/providers/${providerId}`}>‹ Back to dashboard</Button>
          {profileLoading ? (
            <div className="h-6 w-40 bg-zinc-200 dark:bg-zinc-700 rounded animate-pulse mt-2" />
          ) : (
            <Heading>{provider?.name}</Heading>
          )}
          {provider?.code && (
            <p className="text-sm text-zinc-500 font-mono mt-0.5">{provider.code} · Working hours</p>
          )}
        </div>
        <Button onClick={openAdd}>+ Add Slot</Button>
      </div>

      <Divider />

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
