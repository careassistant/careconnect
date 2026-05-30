import { useEffect } from "react";
import { useForm } from "react-hook-form";
import type { CatalogProduct } from "./useCatalog";

type FormValues = {
  name: string;
  sku: string;
  description: string;
  price: number;
  status: "available" | "out_of_stock";
  commission_rate: number;
  max_commission_rate: number;
};

type Props = {
  defaultValues?: Partial<CatalogProduct>;
  onSubmit: (data: Record<string, unknown>) => void;
  isSubmitting: boolean;
  onCancel: () => void;
};

const inputCls =
  "block w-full rounded-lg border border-zinc-300 bg-white px-3 py-1.5 text-sm text-zinc-900 placeholder:text-zinc-400 focus:outline-none focus:ring-2 focus:ring-zinc-900 dark:border-zinc-600 dark:bg-zinc-800 dark:text-white";

const labelCls = "block text-sm font-medium text-zinc-700 dark:text-zinc-300 mb-1";

export function ProductForm({ defaultValues, onSubmit, isSubmitting, onCancel }: Props) {
  const { register, handleSubmit, reset } = useForm<FormValues>({
    defaultValues: {
      name: defaultValues?.name ?? "",
      sku: defaultValues?.sku ?? "",
      description: defaultValues?.description ?? "",
      price: defaultValues?.price_cents ? defaultValues.price_cents / 100 : 0,
      status: defaultValues?.status ?? "available",
      commission_rate: defaultValues?.commission_rate ?? 0,
      max_commission_rate: defaultValues?.max_commission_rate ?? 40,
    },
  });

  useEffect(() => {
    if (defaultValues?.id) {
      reset({
        name: defaultValues.name ?? "",
        sku: defaultValues.sku ?? "",
        description: defaultValues.description ?? "",
        price: defaultValues.price_cents ? defaultValues.price_cents / 100 : 0,
        status: defaultValues.status ?? "available",
        commission_rate: defaultValues.commission_rate ?? 0,
        max_commission_rate: defaultValues.max_commission_rate ?? 40,
      });
    }
  }, [defaultValues?.id]);

  function handleFormSubmit(values: FormValues) {
    onSubmit({
      name: values.name,
      sku: values.sku || undefined,
      description: values.description,
      price_cents: Math.round(values.price * 100),
      status: values.status,
      commission_rate: values.commission_rate,
      max_commission_rate: values.max_commission_rate,
    });
  }

  return (
    <form onSubmit={handleSubmit(handleFormSubmit)} className="space-y-8">
      <fieldset className="space-y-4">
        <legend className="text-sm font-semibold text-zinc-700 dark:text-zinc-300 mb-3">
          Details
        </legend>

        <div>
          <label htmlFor="name" className={labelCls}>Name</label>
          <input id="name" className={inputCls} placeholder="Product name" {...register("name")} />
        </div>

        <div>
          <label htmlFor="sku" className={labelCls}>SKU</label>
          <input id="sku" className={inputCls} placeholder="Leave blank — auto-filled from code if blank" {...register("sku")} />
          <p className="mt-1 text-xs text-zinc-500">Auto-filled from code if left blank.</p>
        </div>

        <div>
          <label htmlFor="description" className={labelCls}>Description</label>
          <input id="description" className={inputCls} placeholder="Brief description" {...register("description")} />
        </div>

        <div className="grid grid-cols-2 gap-4">
          <div>
            <label htmlFor="price" className={labelCls}>Price (₱)</label>
            <input
              id="price"
              type="number"
              min={0}
              step={0.01}
              className={inputCls}
              {...register("price", { valueAsNumber: true })}
            />
          </div>
          <div>
            <label htmlFor="status" className={labelCls}>Status</label>
            <select id="status" className={inputCls} {...register("status")}>
              <option value="available">Available</option>
              <option value="out_of_stock">Out of Stock</option>
            </select>
          </div>
        </div>
      </fieldset>

      <fieldset className="space-y-4">
        <legend className="text-sm font-semibold text-zinc-700 dark:text-zinc-300 mb-3">
          Commission
        </legend>
        <div className="grid grid-cols-2 gap-4">
          <div>
            <label htmlFor="commission_rate" className={labelCls}>Commission Rate (%)</label>
            <input
              id="commission_rate"
              type="number"
              min={0}
              max={100}
              className={inputCls}
              {...register("commission_rate", { valueAsNumber: true })}
            />
          </div>
          <div>
            <label htmlFor="max_commission_rate" className={labelCls}>Max Commission Rate (%)</label>
            <input
              id="max_commission_rate"
              type="number"
              min={0}
              max={100}
              className={inputCls}
              {...register("max_commission_rate", { valueAsNumber: true })}
            />
          </div>
        </div>
      </fieldset>

      <div className="flex justify-end gap-3">
        <button
          type="button"
          onClick={onCancel}
          className="rounded-lg px-4 py-2 text-sm font-medium text-zinc-600 hover:text-zinc-900"
        >
          Cancel
        </button>
        <button
          type="submit"
          disabled={isSubmitting}
          className="rounded-lg bg-zinc-900 px-4 py-2 text-sm font-medium text-white hover:bg-zinc-700 disabled:opacity-50"
        >
          {isSubmitting ? "Saving…" : "Save Product"}
        </button>
      </div>
    </form>
  );
}
