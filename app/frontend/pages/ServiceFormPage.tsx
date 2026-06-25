import { useState } from "react";
import { useNavigate, useParams } from "react-router-dom";
import { Heading } from "@/components/catalyst/heading";
import { Link } from "@/components/catalyst/link";
import { ServiceForm } from "@/features/Catalog/ServiceForm";
import { useCatalogService, useCreateService, useUpdateService } from "@/features/Catalog/useCatalog";

export function ServiceFormPage() {
  const { id } = useParams<{ id?: string }>();
  const isEdit = Boolean(id);
  const navigate = useNavigate();

  const { data: service } = useCatalogService(id!);
  const createMutation = useCreateService();
  const updateMutation = useUpdateService(id!);

  const mutation = isEdit ? updateMutation : createMutation;

  const [serverErrors, setServerErrors] = useState<Record<string, string[]> | undefined>();

  function handleSubmit(data: Record<string, unknown>) {
    setServerErrors(undefined);
    mutation.mutate(data, {
      onSuccess: () => navigate("/catalogs/services"),
      onError: (error: unknown) => {
        const body = (error as { body?: { errors?: Record<string, string[]> } }).body;
        if (body?.errors) setServerErrors(body.errors);
      },
    });
  }

  return (
    <div className="mx-auto max-w-2xl px-4 py-8 space-y-6">
      <div>
        <Link href="/catalogs/services" className="text-sm text-zinc-500 data-hover:text-zinc-950 dark:text-zinc-400 dark:data-hover:text-white">
          ← Back to Catalog
        </Link>
        <Heading className="mt-2">
          {isEdit ? `Edit ${service?.name ?? "Service"}` : "New Service"}
        </Heading>
      </div>

      <ServiceForm
        defaultValues={isEdit ? service : undefined}
        onSubmit={handleSubmit}
        isSubmitting={mutation.isPending}
        onCancel={() => navigate("/catalogs/services")}
        serverErrors={serverErrors}
      />
    </div>
  );
}
