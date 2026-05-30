import { useEffect } from "react";
import { useForm } from "react-hook-form";
import { Button } from "@/components/catalyst/button";
import {
  Field,
  FieldGroup,
  Fieldset,
  Label,
} from "@/components/catalyst/fieldset";
import { Input } from "@/components/catalyst/input";
import { Select } from "@/components/catalyst/select";
import { type ProviderProfile } from "./useProvider";

type FormValues = {
  name: string;
  status: string;
  locale: string;
  timezone: string;
  commission_modifier: number;
  email: string;
  phone: string;
  address: string;
};

type Props = {
  defaultValues?: Partial<ProviderProfile>;
  onSubmit: (data: FormValues) => void;
  isSubmitting: boolean;
  onCancel: () => void;
};

export function ProviderForm({
  defaultValues,
  onSubmit,
  isSubmitting,
  onCancel,
}: Props) {
  const { register, handleSubmit, reset } = useForm<FormValues>({
    defaultValues: {
      name: defaultValues?.name ?? "",
      status: defaultValues?.status ?? "active",
      locale: defaultValues?.locale ?? "en",
      timezone: defaultValues?.timezone ?? "Asia/Manila",
      commission_modifier: defaultValues?.commission_modifier ?? 0,
      email: defaultValues?.email ?? "",
      phone: defaultValues?.phone ?? "",
      address: defaultValues?.address ?? "",
    },
  });

  useEffect(() => {
    if (defaultValues) reset({ ...defaultValues } as FormValues);
  }, [defaultValues?.id]);

  return (
    <form onSubmit={handleSubmit(onSubmit)} className="space-y-8">
      <Fieldset>
        <FieldGroup>
          <Field>
            <Label>Name</Label>
            <Input {...register("name")} placeholder="Full name" />
          </Field>
        </FieldGroup>
      </Fieldset>

      <Fieldset>
        <legend className="text-sm font-semibold text-zinc-700 dark:text-zinc-300 mb-3">
          Settings
        </legend>
        <FieldGroup>
          <div className="grid grid-cols-2 gap-4">
            <Field>
              <Label>Status</Label>
              <Select {...register("status")}>
                <option value="active">Active</option>
                <option value="inactive">Inactive</option>
              </Select>
            </Field>
            <Field>
              <Label>Locale</Label>
              <Select {...register("locale")}>
                <option value="en">English</option>
                <option value="fil">Filipino</option>
              </Select>
            </Field>
          </div>
          <Field>
            <Label>Timezone</Label>
            <Select {...register("timezone")}>
              <option value="Asia/Manila">Asia/Manila</option>
              <option value="UTC">UTC</option>
            </Select>
          </Field>
          <Field>
            <Label>Commission Modifier (%)</Label>
            <Input
              type="number"
              min={0}
              max={40}
              {...register("commission_modifier", { valueAsNumber: true })}
            />
          </Field>
        </FieldGroup>
      </Fieldset>

      <Fieldset>
        <legend className="text-sm font-semibold text-zinc-700 dark:text-zinc-300 mb-3">
          Contacts
        </legend>
        <FieldGroup>
          <Field>
            <Label>Email</Label>
            <Input
              type="email"
              {...register("email")}
              placeholder="email@example.com"
            />
          </Field>
          <Field>
            <Label>Phone</Label>
            <Input
              type="tel"
              {...register("phone")}
              placeholder="+63 900 000 0000"
            />
          </Field>
          <Field>
            <Label>Address</Label>
            <Input {...register("address")} placeholder="Full address" />
          </Field>
        </FieldGroup>
      </Fieldset>

      <div className="flex justify-end gap-3">
        <Button type="button" plain onClick={onCancel}>
          Cancel
        </Button>
        <Button type="submit" disabled={isSubmitting}>
          {isSubmitting ? "Saving…" : "Save Provider"}
        </Button>
      </div>
    </form>
  );
}
