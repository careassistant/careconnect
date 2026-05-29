import { useNavigate, useParams } from "react-router-dom";
import { Heading } from "@/components/catalyst/heading";
import { Link } from "@/components/catalyst/link";
import { StaffForm } from "@/features/Staff/StaffForm";
import {
  useStaffMember,
  useCreateStaff,
  useUpdateStaff,
} from "@/features/Staff/useStaff";

export function StaffFormPage() {
  const { id } = useParams<{ id?: string }>();
  const isEdit = Boolean(id);
  const navigate = useNavigate();

  const { data: staff } = useStaffMember(id!);
  const createMutation = useCreateStaff();
  const updateMutation = useUpdateStaff(id!);

  const mutation = isEdit ? updateMutation : createMutation;

  function handleSubmit(data: Record<string, unknown>) {
    mutation.mutate(data, {
      onSuccess: () => navigate("/staff"),
    });
  }

  return (
    <div className="mx-auto max-w-2xl px-4 py-8 space-y-6">
      <div>
        <Link href="/staff" className="text-sm text-zinc-500 hover:text-zinc-900">
          ← Back to Staff
        </Link>
        <Heading className="mt-2">
          {isEdit ? `Edit ${staff?.name ?? "Staff"}` : "New Staff"}
        </Heading>
      </div>

      <StaffForm
        defaultValues={isEdit ? staff : undefined}
        onSubmit={handleSubmit}
        isSubmitting={mutation.isPending}
        onCancel={() => navigate("/staff")}
      />
    </div>
  );
}
