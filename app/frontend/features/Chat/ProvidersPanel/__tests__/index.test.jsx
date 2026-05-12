import { render, screen } from "@testing-library/react";
import { useEffect } from "react";
import { List } from "immutable";
import { CareAppProvider, useCareApp } from "../../CareAppContext";
import { ProvidersPanel } from "../index";

function ContextSeeder({ providers, children }) {
  const { setProviders } = useCareApp();
  useEffect(() => {
    if (providers) setProviders(providers);
  }, []); // eslint-disable-line react-hooks/exhaustive-deps
  return children;
}

function renderPanel(providers) {
  return render(
    <CareAppProvider>
      <ContextSeeder providers={providers}>
        <ProvidersPanel />
      </ContextSeeder>
    </CareAppProvider>,
  );
}

describe("ProvidersPanel", () => {
  it("shows 'Providers' title", () => {
    renderPanel();
    expect(screen.getByText("Providers")).toBeInTheDocument();
  });

  it("shows empty state when no providers", () => {
    renderPanel(new List([]));
    expect(screen.getByText(/no providers on duty/i)).toBeInTheDocument();
  });

  it("renders provider names from context", () => {
    renderPanel(
      new List([
        {
          name: "Theo",
          code: "P1",
          availability: "available",
          in_progress_queue: null,
        },
      ]),
    );
    expect(screen.getByText("Theo")).toBeInTheDocument();
  });
});
