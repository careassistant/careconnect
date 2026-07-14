import { useNavigate, useParams } from "react-router-dom";
import { Heading } from "@/components/catalyst/heading";
import { Link } from "@/components/catalyst/link";
import { CustomerForm } from "@/features/Customer/CustomerForm";
import {
  useCustomerProfile,
  useCreateCustomer,
  useUpdateCustomer,
} from "@/features/Customer/useCustomer";

export function CustomerFormPage() {
  const { id } = useParams<{ id?: string }>();
  const isEdit = Boolean(id);
  const navigate = useNavigate();

  const { data: customer } = useCustomerProfile(id!);
  const createMutation = useCreateCustomer();
  const updateMutation = useUpdateCustomer(id!);

  const mutation = isEdit ? updateMutation : createMutation;

  function handleSubmit(data: Record<string, unknown>) {
    mutation.mutate(data, {
      onSuccess: (saved: unknown) =>
        navigate(`/customers/${(saved as { id: string }).id}`),
    });
  }

  return (
    <div className="mx-auto max-w-2xl px-4 py-8 space-y-6">
      <div>
        <Link
          href={customer ? `/customers/${customer.id}` : "/customers"}
          className="text-sm text-zinc-500 data-hover:text-zinc-950 dark:text-zinc-400 dark:data-hover:text-white"
        >
          ← Back
        </Link>
        <Heading className="mt-2">
          {isEdit ? `Edit ${customer?.name ?? "Customer"}` : "New Customer"}
        </Heading>
      </div>

      <CustomerForm
        defaultValues={isEdit ? customer : undefined}
        onSubmit={handleSubmit}
        isSubmitting={mutation.isPending}
        onCancel={() => navigate("/customers")}
      />
    </div>
  );
}
