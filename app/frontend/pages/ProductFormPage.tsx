import { useNavigate, useParams } from "react-router-dom";
import { Link } from "@/components/catalyst/link";
import { ProductForm } from "@/features/Catalog/ProductForm";
import { useCatalogProduct, useCreateProduct, useUpdateProduct } from "@/features/Catalog/useCatalog";

export function ProductFormPage() {
  const { id } = useParams<{ id?: string }>();
  const isEdit = Boolean(id);
  const navigate = useNavigate();

  const { data: product } = useCatalogProduct(id!);
  const createMutation = useCreateProduct();
  const updateMutation = useUpdateProduct(id!);

  const mutation = isEdit ? updateMutation : createMutation;

  function handleSubmit(data: Record<string, unknown>) {
    mutation.mutate(data, {
      onSuccess: () => navigate("/catalogs"),
    });
  }

  return (
    <div className="mx-auto max-w-2xl px-4 py-8 space-y-6">
      <div>
        <Link href="/catalogs" className="text-sm text-zinc-500 data-hover:text-zinc-950 dark:text-zinc-400 dark:data-hover:text-white">
          ← Back to Catalog
        </Link>
        <h1 className="mt-2 text-xl font-semibold text-zinc-900 dark:text-white">
          {isEdit ? `Edit ${product?.name ?? "Product"}` : "New Product"}
        </h1>
      </div>

      <ProductForm
        defaultValues={isEdit ? product : undefined}
        onSubmit={handleSubmit}
        isSubmitting={mutation.isPending}
        onCancel={() => navigate("/catalogs")}
      />
    </div>
  );
}
