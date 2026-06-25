import { useEffect } from "react";
import { useForm } from "react-hook-form";
import { Button } from "@/components/catalyst/button";
import { Description, ErrorMessage, Field, Fieldset, FieldGroup, Label, Legend } from "@/components/catalyst/fieldset";
import { Input } from "@/components/catalyst/input";
import { Select } from "@/components/catalyst/select";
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
  serverErrors?: Record<string, string[]>;
};

const FIELD_MAP: Partial<Record<keyof CatalogProduct, keyof FormValues>> = {
  price_cents: "price",
};

function toFormField(railsField: string): keyof FormValues {
  return (FIELD_MAP[railsField as keyof CatalogProduct] ?? railsField) as keyof FormValues;
}

export function ProductForm({ defaultValues, onSubmit, isSubmitting, onCancel, serverErrors }: Props) {
  const { register, handleSubmit, reset, setError, formState: { errors } } = useForm<FormValues>({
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

  useEffect(() => {
    if (!serverErrors) return;
    for (const [field, messages] of Object.entries(serverErrors)) {
      setError(toFormField(field), { message: messages.join(", ") });
    }
  }, [serverErrors]);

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
      <Fieldset>
        <Legend>Details</Legend>
        <FieldGroup>
          <Field>
            <Label>Name</Label>
            <Input placeholder="Product name" {...register("name")} />
            {errors.name && <ErrorMessage>{errors.name.message}</ErrorMessage>}
          </Field>
          <Field>
            <Label>SKU</Label>
            <Input placeholder="Leave blank to auto-fill from code" {...register("sku")} />
            <Description>Auto-filled from code if left blank.</Description>
            {errors.sku && <ErrorMessage>{errors.sku.message}</ErrorMessage>}
          </Field>
          <Field>
            <Label>Description</Label>
            <Input placeholder="Brief description" {...register("description")} />
            {errors.description && <ErrorMessage>{errors.description.message}</ErrorMessage>}
          </Field>
          <div className="grid grid-cols-2 gap-6">
            <Field>
              <Label>Price (₱)</Label>
              <Input type="number" min={0} step={0.01} {...register("price", { valueAsNumber: true })} />
              {errors.price && <ErrorMessage>{errors.price.message}</ErrorMessage>}
            </Field>
            <Field>
              <Label>Status</Label>
              <Select {...register("status")}>
                <option value="available">Available</option>
                <option value="out_of_stock">Out of Stock</option>
              </Select>
              {errors.status && <ErrorMessage>{errors.status.message}</ErrorMessage>}
            </Field>
          </div>
        </FieldGroup>
      </Fieldset>

      <Fieldset>
        <Legend>Commission</Legend>
        <FieldGroup>
          <div className="grid grid-cols-2 gap-6">
            <Field>
              <Label>Commission Rate (%)</Label>
              <Input type="number" min={0} max={100} {...register("commission_rate", { valueAsNumber: true })} />
              {errors.commission_rate && <ErrorMessage>{errors.commission_rate.message}</ErrorMessage>}
            </Field>
            <Field>
              <Label>Max Commission Rate (%)</Label>
              <Input type="number" min={0} max={100} {...register("max_commission_rate", { valueAsNumber: true })} />
              {errors.max_commission_rate && <ErrorMessage>{errors.max_commission_rate.message}</ErrorMessage>}
            </Field>
          </div>
        </FieldGroup>
      </Fieldset>

      <div className="flex justify-end gap-3">
        <Button plain type="button" onClick={onCancel}>Cancel</Button>
        <Button type="submit" disabled={isSubmitting}>
          {isSubmitting ? "Saving…" : "Save Product"}
        </Button>
      </div>
    </form>
  );
}
