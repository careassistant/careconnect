import { render, screen, fireEvent } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { CatalogPage } from "../../../pages/CatalogPage";

jest.mock("@/features/Catalog/useCatalog", () => ({
  useCatalogServices: jest.fn().mockReturnValue({
    data: [
      {
        id: 1, code: "SVC-1", name: "Haircut", description: null,
        price_cents: 35_000, status: "available", commission_rate: 30, max_commission_rate: 40,
        max_commission_amount_cents: 14_000, created_at: "2026-07-01T00:00:00Z", updated_at: "2026-07-10T00:00:00Z",
      },
    ],
    isLoading: false,
    error: null,
  }),
  useCatalogProducts: jest.fn().mockReturnValue({
    data: [
      {
        id: 2, code: "PRD-1", sku: "SKU-001", name: "Shampoo", description: null,
        price_cents: 55_000, status: "available", commission_rate: 20, max_commission_rate: 30,
        max_commission_amount_cents: 16_500, created_at: "2026-07-02T00:00:00Z", updated_at: "2026-07-11T00:00:00Z",
      },
    ],
    isLoading: false,
    error: null,
  }),
  useIsAdmin: jest.fn().mockReturnValue(false),
  useDeleteService: jest.fn().mockReturnValue({ mutate: jest.fn() }),
  useDeleteProduct: jest.fn().mockReturnValue({ mutate: jest.fn() }),
}));

function renderPage(initialEntries: string[] = ["/"]) {
  return render(
    <MemoryRouter initialEntries={initialEntries}>
      <CatalogPage />
    </MemoryRouter>,
  );
}

describe("CatalogPage", () => {
  it("renders the Services tab by default", () => {
    renderPage();
    expect(screen.getByText("Haircut")).toBeInTheDocument();
    expect(screen.queryByText("Shampoo")).not.toBeInTheDocument();
  });

  it("switches to Products tab when clicked", () => {
    renderPage();
    fireEvent.click(screen.getByRole("button", { name: /products/i }));
    expect(screen.getByText("Shampoo")).toBeInTheDocument();
    expect(screen.queryByText("Haircut")).not.toBeInTheDocument();
  });

  it("shows Products tab by default when initial URL ends with /products", () => {
    renderPage(["/catalogs/products"]);
    expect(screen.getByText("Shampoo")).toBeInTheDocument();
    expect(screen.queryByText("Haircut")).not.toBeInTheDocument();
  });

  it("shows Services tab by default when initial URL ends with /services", () => {
    renderPage(["/catalogs/services"]);
    expect(screen.getByText("Haircut")).toBeInTheDocument();
    expect(screen.queryByText("Shampoo")).not.toBeInTheDocument();
  });

  it("hides New Item button when not admin", () => {
    renderPage();
    expect(screen.queryByRole("button", { name: /new item/i })).not.toBeInTheDocument();
  });

  it("shows New Item button when admin", () => {
    const { useIsAdmin } = require("@/features/Catalog/useCatalog");
    useIsAdmin.mockReturnValue(true);
    renderPage();
    expect(screen.getByRole("button", { name: /new item/i })).toBeInTheDocument();
  });
});
