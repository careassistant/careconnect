import { render, screen, fireEvent } from "@testing-library/react";
import { MemoryRouter, Routes, Route } from "react-router-dom";
import { CatalogShowPage } from "../../../pages/CatalogShowPage";

const mockService = {
  id: 1,
  code: "SVC-1",
  name: "Haircut",
  description: "Classic cut",
  price_cents: 35_000,
  status: "available",
  commission_rate: 30,
  max_commission_rate: 40,
  max_commission_amount_cents: 14_000,
  created_at: "2026-07-01T00:00:00Z",
  updated_at: "2026-07-10T00:00:00Z",
};

const mockReport = {
  days: 30,
  orders_count: 5,
  revenue_cents: 175_000,
  last_ordered_at: "2026-07-15T00:00:00Z",
  attendant_frequency: [
    { name: "Maria Cruz", count: 3 },
    { name: "Unassigned", count: 2 },
  ],
};

const adminUser = {
  id: 1,
  name: "Admin",
  organizations: [
    { id: "org-1", roles: ["admin"], current: true, organization: "Acme" },
  ],
};

const mockUseCurrentUser = jest.fn();
const mockUseCatalogServiceReport = jest.fn();

jest.mock("@/features/Catalog/useCatalog", () => ({
  useCatalogService: jest.fn(() => ({ data: mockService, isLoading: false })),
  useCatalogProduct: jest.fn(() => ({ data: undefined, isLoading: false })),
  useCatalogServiceReport: (...args: unknown[]) =>
    mockUseCatalogServiceReport(...args),
  useCatalogProductReport: jest.fn(() => ({
    data: undefined,
    isLoading: false,
  })),
  useCurrentUser: () => mockUseCurrentUser(),
}));

function renderPage() {
  return render(
    <MemoryRouter initialEntries={["/catalogs/services/1"]}>
      <Routes>
        <Route path="/catalogs/services/:id" element={<CatalogShowPage />} />
        <Route path="/catalogs/services" element={<div>catalog list</div>} />
      </Routes>
    </MemoryRouter>,
  );
}

describe("CatalogShowPage", () => {
  beforeEach(() => {
    mockUseCurrentUser.mockReturnValue({ data: adminUser, isLoading: false });
    mockUseCatalogServiceReport.mockReturnValue({
      data: mockReport,
      isLoading: false,
    });
  });

  it("renders item details and commission info", () => {
    renderPage();
    expect(screen.getByText("Haircut")).toBeInTheDocument();
    expect(screen.getByText("SVC-1")).toBeInTheDocument();
    expect(screen.getByText("Classic cut")).toBeInTheDocument();
    expect(screen.getByText("30%")).toBeInTheDocument();
    expect(screen.getByText("40%")).toBeInTheDocument();
    expect(screen.getByText("₱140.00")).toBeInTheDocument();
  });

  it("renders stat tiles from the report", () => {
    renderPage();
    expect(screen.getByText("5")).toBeInTheDocument();
    expect(screen.getByText("₱1,750.00")).toBeInTheDocument();
    expect(screen.getByText("Jul 15, 2026")).toBeInTheDocument();
  });

  it("defaults to the 30-day window and switches on pill click", () => {
    renderPage();
    expect(mockUseCatalogServiceReport).toHaveBeenLastCalledWith("1", 30);

    fireEvent.click(screen.getByRole("button", { name: "7d" }));
    expect(mockUseCatalogServiceReport).toHaveBeenLastCalledWith("1", 7);

    fireEvent.click(screen.getByRole("button", { name: "90d" }));
    expect(mockUseCatalogServiceReport).toHaveBeenLastCalledWith("1", 90);
  });

  it("redirects non-admins to the catalog list", () => {
    mockUseCurrentUser.mockReturnValue({
      data: {
        ...adminUser,
        organizations: [
          {
            id: "org-1",
            roles: ["staff"],
            current: true,
            organization: "Acme",
          },
        ],
      },
      isLoading: false,
    });
    renderPage();
    expect(screen.getByText("catalog list")).toBeInTheDocument();
    expect(screen.queryByText("Haircut")).not.toBeInTheDocument();
  });

  it("does not redirect while the current user is loading", () => {
    mockUseCurrentUser.mockReturnValue({ data: undefined, isLoading: true });
    renderPage();
    expect(screen.queryByText("catalog list")).not.toBeInTheDocument();
  });

  it("does not flash the chart empty state while the current user is loading", () => {
    mockUseCurrentUser.mockReturnValue({ data: undefined, isLoading: true });
    mockUseCatalogServiceReport.mockReturnValue({
      data: undefined,
      isLoading: false,
    });
    renderPage();
    expect(
      screen.queryByText("No orders for this period"),
    ).not.toBeInTheDocument();
  });
});
