import { useState } from "react";
import { Button } from "@/components/catalyst/button";
import { Input } from "@/components/catalyst/input";
import { Heading } from "@/components/catalyst/heading";
import { ProviderList } from "@/features/Provider/ProviderList";
import { useProviderList } from "@/features/Provider/useProvider";

export function ProviderPage() {
  const [q, setQ] = useState("");
  const { data: providers = [], isLoading, error } = useProviderList(q || undefined);

  return (
    <div className="mx-auto max-w-4xl px-4 py-8 space-y-6">
      <div className="flex items-center justify-between">
        <Heading>Providers</Heading>
        <Button href="/providers/new">+ New Provider</Button>
      </div>

      <Input
        placeholder="Search by name or code…"
        value={q}
        onChange={(e) => setQ(e.target.value)}
      />

      {isLoading && (
        <p className="text-sm text-zinc-500 py-8 text-center">Loading…</p>
      )}
      {error && (
        <p className="text-sm text-red-500 py-8 text-center">
          Failed to load providers.
        </p>
      )}
      {!isLoading && !error && <ProviderList providers={providers} />}
    </div>
  );
}
