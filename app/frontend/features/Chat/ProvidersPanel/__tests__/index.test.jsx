import { render, screen } from "@testing-library/react";
import { useEffect } from "react";
import { List } from "immutable";
import { CareAppProvider, useCareApp } from "../../CareAppContext";
import { ProvidersPanel } from "../index";

jest.mock("react-router-dom", () => ({
  useNavigate: () => jest.fn(),
}));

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

const AVAILABLE_PROVIDER = {
  name: "Theo",
  id: "p1",
  code: "P1",
  availability: "available",
  in_progress_queue: null,
};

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
    renderPanel(new List([AVAILABLE_PROVIDER]));
    expect(screen.getByText("Theo")).toBeInTheDocument();
  });

  it("shows provider count badge when providers are present", () => {
    renderPanel(new List([AVAILABLE_PROVIDER]));
    expect(screen.getAllByText("1").length).toBeGreaterThanOrEqual(1);
  });

  it("omits count badge when list is empty", () => {
    renderPanel(new List([]));
    expect(screen.queryByText(/^\d+$/)).not.toBeInTheDocument();
  });
});
