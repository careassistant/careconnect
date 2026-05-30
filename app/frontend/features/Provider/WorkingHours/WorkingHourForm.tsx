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
import {
  type WorkingHour,
  useCreateWorkingHour,
  useUpdateWorkingHour,
} from "./useWorkingHours";

const WDAYS = [
  { value: 0, label: "Sunday" },
  { value: 1, label: "Monday" },
  { value: 2, label: "Tuesday" },
  { value: 3, label: "Wednesday" },
  { value: 4, label: "Thursday" },
  { value: 5, label: "Friday" },
  { value: 6, label: "Saturday" },
];

function toTimeString(hour: number): string {
  return String(hour).padStart(2, "0") + ":00";
}

function fromTimeString(time: string): number {
  return parseInt(time.split(":")[0], 10);
}

type FormValues = {
  wday: number;
  opening: string;
  closing: string;
  slots?: number;
  timezone?: string;
};

type Props = {
  providerId: number | string;
  showSlots?: boolean;
  showTimezone?: boolean;
  workingHour?: WorkingHour | null;
  onSave: () => void;
  onCancel: () => void;
};

export function WorkingHourForm({
  providerId,
  showSlots = false,
  showTimezone = false,
  workingHour = null,
  onSave,
  onCancel,
}: Props) {
  const isEdit = workingHour !== null;
  const createMutation = useCreateWorkingHour(providerId);
  const updateMutation = useUpdateWorkingHour(providerId);

  const { register, handleSubmit, reset } = useForm<FormValues>({
    defaultValues: workingHour
      ? {
          wday: workingHour.wday,
          opening: toTimeString(workingHour.opening),
          closing: toTimeString(workingHour.closing),
          slots: workingHour.slots,
          timezone: workingHour.timezone,
        }
      : {
          wday: 1,
          opening: "09:00",
          closing: "17:00",
          slots: 1,
        },
  });

  useEffect(() => {
    if (workingHour) {
      reset({
        wday: workingHour.wday,
        opening: toTimeString(workingHour.opening),
        closing: toTimeString(workingHour.closing),
        slots: workingHour.slots,
        timezone: workingHour.timezone,
      });
    } else {
      reset({ wday: 1, opening: "09:00", closing: "17:00", slots: 1 });
    }
  }, [workingHour?.id]);

  function onSubmit(values: FormValues) {
    const payload: Record<string, unknown> = {
      wday: Number(values.wday),
      opening: fromTimeString(values.opening),
      closing: fromTimeString(values.closing),
    };
    if (showSlots && values.slots !== undefined) payload.slots = values.slots;
    if (showTimezone && values.timezone) payload.timezone = values.timezone;

    if (isEdit) {
      updateMutation.mutate(
        { id: workingHour!.id, ...payload },
        { onSuccess: onSave }
      );
    } else {
      createMutation.mutate(payload, { onSuccess: onSave });
    }
  }

  const isPending = isEdit ? updateMutation.isPending : createMutation.isPending;

  return (
    <form
      onSubmit={handleSubmit(onSubmit)}
      className="space-y-4 border rounded-lg p-4 bg-zinc-50 dark:bg-zinc-800"
    >
      <Fieldset>
        <FieldGroup>
          <div className="grid grid-cols-3 gap-4">
            <Field>
              <Label>Day</Label>
              <Select {...register("wday", { valueAsNumber: true })}>
                {WDAYS.map(({ value, label }) => (
                  <option key={value} value={value}>
                    {label}
                  </option>
                ))}
              </Select>
            </Field>
            <Field>
              <Label>From</Label>
              <Input type="time" {...register("opening")} />
            </Field>
            <Field>
              <Label>To</Label>
              <Input type="time" {...register("closing")} />
            </Field>
          </div>

          {showSlots && (
            <Field>
              <Label>Slots</Label>
              <Input
                type="number"
                min={1}
                {...register("slots", { valueAsNumber: true })}
              />
            </Field>
          )}

          {showTimezone && (
            <Field>
              <Label>Timezone</Label>
              <Select {...register("timezone")}>
                <option value="Asia/Manila">Asia/Manila</option>
                <option value="UTC">UTC</option>
              </Select>
            </Field>
          )}
        </FieldGroup>
      </Fieldset>

      <div className="flex justify-end gap-3">
        <Button type="button" plain onClick={onCancel}>
          Cancel
        </Button>
        <Button type="submit" disabled={isPending}>
          {isPending ? "Saving…" : "Save"}
        </Button>
      </div>
    </form>
  );
}
