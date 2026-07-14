import { useEffect } from "react";
import { useForm } from "react-hook-form";
import { Button } from "@/components/catalyst/button";
import {
  Field,
  FieldGroup,
  Fieldset,
  Label,
  ErrorMessage,
  Legend,
} from "@/components/catalyst/fieldset";
import { Input } from "@/components/catalyst/input";
import { type CustomerProfile } from "./useCustomer";

type FormValues = {
  name: string;
  email: string;
  msisdn: string;
  full_address: string;
  birth_date: string;
};

type Props = {
  defaultValues?: Partial<CustomerProfile>;
  onSubmit: (data: FormValues) => void;
  isSubmitting: boolean;
  onCancel: () => void;
};

export function CustomerForm({
  defaultValues,
  onSubmit,
  isSubmitting,
  onCancel,
}: Props) {
  const { register, handleSubmit, reset, watch } = useForm<FormValues>({
    defaultValues: {
      name: defaultValues?.name ?? "",
      email: defaultValues?.email ?? "",
      msisdn: defaultValues?.msisdn ?? "",
      full_address: defaultValues?.full_address ?? "",
      birth_date: defaultValues?.birth_date ?? "",
    },
  });

  useEffect(() => {
    if (defaultValues) reset({ ...defaultValues } as FormValues);
  }, [defaultValues?.id]);

  const email = watch("email");
  const msisdn = watch("msisdn");
  const contactMissing = !email && !msisdn;

  const handleFormSubmit = (data: FormValues) => {
    onSubmit(data);
  };

  return (
    <form onSubmit={handleSubmit(handleFormSubmit)} className="space-y-8">
      <Fieldset>
        <FieldGroup>
          <Field>
            <Label>Name</Label>
            <Input {...register("name")} placeholder="Full name" />
          </Field>
          <Field>
            <Label>Birth Date</Label>
            <Input type="date" {...register("birth_date")} />
          </Field>
        </FieldGroup>
      </Fieldset>

      <Fieldset>
        <Legend>Contact (email or phone required)</Legend>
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
              {...register("msisdn")}
              placeholder="+63 900 000 0000"
            />
          </Field>
          <Field>
            <Label>Address</Label>
            <Input {...register("full_address")} placeholder="Full address" />
          </Field>
          {contactMissing && (
            <Field>
              <ErrorMessage>Enter an email or phone number.</ErrorMessage>
            </Field>
          )}
        </FieldGroup>
      </Fieldset>

      <div className="flex justify-end gap-3">
        <Button type="button" plain onClick={onCancel}>
          Cancel
        </Button>
        <Button type="submit" disabled={isSubmitting || contactMissing}>
          {isSubmitting ? "Saving…" : "Save Customer"}
        </Button>
      </div>
    </form>
  );
}
