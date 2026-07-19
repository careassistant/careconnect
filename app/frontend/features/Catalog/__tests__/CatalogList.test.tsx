import { render, screen, fireEvent } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import { CatalogList } from "../CatalogList";
import type { CatalogService } from "../useCatalog";

const SERVICE: CatalogService = {
  id: 1,
  code: "SVC-ABC1",
  name: "Haircut",
  description: null,
  price_cents: 35000,
  status: "available",
  commission_rate: 30,
  max_commission_rate: 40,
  max_commission_amount_cents: 14_000,
  created_at: "2026-07-01T00:00:00Z",
  updated_at: "2026-07-10T00:00:00Z",
};

const UNAVAILABLE: CatalogService = {
  ...SERVICE,
  id: 2,
  name: "Manicure",
  status: "unavailable",
};

function renderList(
  overrides: Partial<React.ComponentProps<typeof CatalogList>> = {},
) {
  const props = {
    items: [SERVICE],
    kind: "services" as const,
    isAdmin: false,
    onEdit: jest.fn(),
    onDelete: jest.fn(),
    ...overrides,
  };
  return {
    ...render(
      <MemoryRouter>
        <CatalogList {...props} />
      </MemoryRouter>,
    ),
    ...props,
  };
}

describe("CatalogList", () => {
  it("renders item code, name, and formatted price", () => {
    renderList();
    expect(screen.getByText("SVC-ABC1")).toBeInTheDocument();
    expect(screen.getByText("Haircut")).toBeInTheDocument();
    expect(screen.getByText("₱350.00")).toBeInTheDocument();
  });

  it("renders available badge", () => {
    renderList();
    expect(screen.getByText("available")).toBeInTheDocument();
  });

  it("renders unavailable badge", () => {
    renderList({ items: [UNAVAILABLE] });
    expect(screen.getByText("unavailable")).toBeInTheDocument();
  });

  it("shows empty state when no items", () => {
    renderList({ items: [] });
    expect(screen.getByText(/no items yet/i)).toBeInTheDocument();
  });

  describe("when isAdmin is false", () => {
    it("does not render the Edit button", () => {
      renderList({ isAdmin: false });
      expect(
        screen.queryByRole("button", { name: /edit/i }),
      ).not.toBeInTheDocument();
    });

    it("does not render the more-options menu button", () => {
      renderList({ isAdmin: false });
      expect(screen.queryByLabelText(/more options/i)).not.toBeInTheDocument();
    });

    it("renders plain text names for non-admins", () => {
      renderList({ isAdmin: false });
      expect(
        screen.queryByRole("link", { name: SERVICE.name }),
      ).not.toBeInTheDocument();
    });
  });

  describe("when isAdmin is true", () => {
    it("renders the Edit button and calls onEdit with item id", () => {
      const { onEdit } = renderList({ isAdmin: true });
      fireEvent.click(screen.getByRole("button", { name: /edit/i }));
      expect(onEdit).toHaveBeenCalledWith(SERVICE.id);
    });

    it("links item names to the show page for admins", () => {
      renderList({ isAdmin: true });
      const link = screen.getByRole("link", { name: SERVICE.name });
      expect(link).toHaveAttribute("href", `/catalogs/services/${SERVICE.id}`);
    });

    xit("renders Delete option and calls onDelete with item id when confirmed", () => {
      window.confirm = jest.fn().mockReturnValue(true);
      const { onDelete } = renderList({ isAdmin: true });
      fireEvent.click(screen.getByLabelText(/more options/i));
      fireEvent.click(screen.getByText(/delete/i));
      expect(onDelete).toHaveBeenCalledWith(SERVICE.id);
    });

    xit("does not call onDelete when confirm is cancelled", () => {
      window.confirm = jest.fn().mockReturnValue(false);
      const { onDelete } = renderList({ isAdmin: true });
      fireEvent.click(screen.getByLabelText(/more options/i));
      fireEvent.click(screen.getByText(/delete/i));
      expect(onDelete).not.toHaveBeenCalled();
    });
  });
});
