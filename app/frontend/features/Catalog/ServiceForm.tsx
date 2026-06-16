import { useEffect } from "react";
import { useForm } from "react-hook-form";
import { Button } from "@/components/catalyst/button";
import { Field, Fieldset, FieldGroup, Label, Legend } from "@/components/catalyst/fieldset";
import { Input } from "@/components/catalyst/input";
import { Select } from "@/components/catalyst/select";
import type { CatalogService } from "./useCatalog";

type FormValues = {
  name: string;
  description: string;
  price: number;
  status: "available" | "unavailable";
  commission_rate: number;
  max_commission_rate: number;
};

type Props = {
  defaultValues?: Partial<CatalogService>;
  onSubmit: (data: Record<string, unknown>) => void;
  isSubmitting: boolean;
  onCancel: () => void;
};

export function ServiceForm({ defaultValues, onSubmit, isSubmitting, onCancel }: Props) {
  const { register, handleSubmit, reset } = useForm<FormValues>({
    defaultValues: {
      name: defaultValues?.name ?? "",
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
            <Input placeholder="Service name" {...register("name")} />
          </Field>
          <Field>
            <Label>Description</Label>
            <Input placeholder="Brief description" {...register("description")} />
          </Field>
          <div className="grid grid-cols-2 gap-6">
            <Field>
              <Label>Price (₱)</Label>
              <Input type="number" min={0} step={0.01} {...register("price", { valueAsNumber: true })} />
            </Field>
            <Field>
              <Label>Status</Label>
              <Select {...register("status")}>
                <option value="available">Available</option>
                <option value="unavailable">Unavailable</option>
              </Select>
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
            </Field>
            <Field>
              <Label>Max Commission Rate (%)</Label>
              <Input type="number" min={0} max={100} {...register("max_commission_rate", { valueAsNumber: true })} />
            </Field>
          </div>
        </FieldGroup>
      </Fieldset>

      <div className="flex justify-end gap-3">
        <Button plain type="button" onClick={onCancel}>Cancel</Button>
        <Button type="submit" disabled={isSubmitting}>
          {isSubmitting ? "Saving…" : "Save Service"}
        </Button>
      </div>
    </form>
  );
}
