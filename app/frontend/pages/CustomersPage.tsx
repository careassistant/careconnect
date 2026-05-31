import { Heading } from "@/components/catalyst/heading";

export function CustomersPage() {
  return (
    <div className="mx-auto max-w-4xl px-4 py-8 space-y-6">
      <Heading>Customers</Heading>

      <div className="flex flex-col items-center justify-center gap-2 rounded-xl border border-dashed border-zinc-300 py-20 text-center dark:border-zinc-700">
        <p className="text-lg font-medium text-zinc-700 dark:text-zinc-200">
          Coming soon
        </p>
        <p className="text-sm text-zinc-500">
          Customer management is on the way.
        </p>
      </div>
    </div>
  );
}
