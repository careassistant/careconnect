import { useNavigate, useParams } from "react-router-dom";
import { Heading } from "@/components/catalyst/heading";
import { Link } from "@/components/catalyst/link";
import { ProviderForm } from "@/features/Provider/ProviderForm";
import {
  useProviderProfile,
  useCreateProvider,
  useUpdateProvider,
} from "@/features/Provider/useProvider";

export function ProviderFormPage() {
  const { id } = useParams<{ id?: string }>();
  const isEdit = Boolean(id);
  const navigate = useNavigate();

  const { data: provider } = useProviderProfile(id!);
  const createMutation = useCreateProvider();
  const updateMutation = useUpdateProvider(id!);

  const mutation = isEdit ? updateMutation : createMutation;

  function handleSubmit(data: Record<string, unknown>) {
    mutation.mutate(data, {
      onSuccess: () => navigate("/providers/page"),
    });
  }

  return (
    <div className="mx-auto max-w-2xl px-4 py-8 space-y-6">
      <div>
        <Link href={ provider ? `/providers/${provider.id}` : "/providers/page" } className="text-sm text-zinc-500 data-hover:text-zinc-950 dark:text-zinc-400 dark:data-hover:text-white">
          ← Back
        </Link>
        <Heading className="mt-2">
          {isEdit ? `Edit ${provider?.name ?? "Provider"}` : "New Provider"}
        </Heading>
      </div>

      <ProviderForm
        defaultValues={isEdit ? provider : undefined}
        onSubmit={handleSubmit}
        isSubmitting={mutation.isPending}
        onCancel={() => navigate("/providers/page")}
      />
    </div>
  );
}
