import { PanelShell } from "../PanelShell";
import { useCareApp } from "../CareAppContext";
import { ProviderList } from "./ProviderList";

export function ProvidersPanel() {
  const { providers } = useCareApp();
  return (
    <PanelShell
      title="Providers"
      count={providers.size > 0 ? providers.size : undefined}
    >
      <ProviderList providers={providers} />
    </PanelShell>
  );
}
