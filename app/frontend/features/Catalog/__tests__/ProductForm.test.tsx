import { render, screen, fireEvent, waitFor } from "@testing-library/react";
import { ProductForm } from "../ProductForm";

function renderForm(overrides: Partial<React.ComponentProps<typeof ProductForm>> = {}) {
  const props = {
    onSubmit: jest.fn(),
    isSubmitting: false,
    onCancel: jest.fn(),
    ...overrides,
  };
  return { ...render(<ProductForm {...props} />), ...props };
}

describe("ProductForm", () => {
  it("renders Name, SKU, Description, Price, Status, Commission Rate, Max Commission Rate", () => {
    renderForm();
    expect(screen.getByLabelText(/^name/i)).toBeInTheDocument();
    expect(screen.getByLabelText(/sku/i)).toBeInTheDocument();
    expect(screen.getByLabelText(/description/i)).toBeInTheDocument();
    expect(screen.getByLabelText(/price/i)).toBeInTheDocument();
    expect(screen.getByLabelText(/status/i)).toBeInTheDocument();
    expect(screen.getByLabelText(/^commission rate/i)).toBeInTheDocument();
    expect(screen.getByLabelText(/max commission rate/i)).toBeInTheDocument();
  });

  it("calls onSubmit with price_cents converted from peso input", async () => {
    const { onSubmit } = renderForm();

    fireEvent.change(screen.getByLabelText(/^name/i), { target: { value: "Shampoo" } });
    fireEvent.change(screen.getByLabelText(/price/i), { target: { value: "500" } });
    fireEvent.click(screen.getByRole("button", { name: /save product/i }));

    await waitFor(() => {
      expect(onSubmit).toHaveBeenCalledWith(
        expect.objectContaining({ name: "Shampoo", price_cents: 50_000 }),
      );
    });
  });

  it("shows hint that SKU auto-fills from code if blank", () => {
    renderForm();
    expect(screen.getByText(/auto-filled from code/i)).toBeInTheDocument();
  });

  it("populates fields from defaultValues in edit mode", () => {
    renderForm({
      defaultValues: {
        id: 1, code: "PRD-1", sku: "SKU-001", name: "Argan Oil",
        description: null, price_cents: 75_000, status: "available",
        commission_rate: 20, max_commission_rate: 30,
      },
    });
    expect(screen.getByLabelText(/^name/i)).toHaveValue("Argan Oil");
    expect(screen.getByLabelText(/sku/i)).toHaveValue("SKU-001");
  });

  it("calls onCancel when Cancel is clicked", () => {
    const { onCancel } = renderForm();
    fireEvent.click(screen.getByRole("button", { name: /cancel/i }));
    expect(onCancel).toHaveBeenCalled();
  });

  describe("serverErrors", () => {
    it("shows error message under the Name field when serverErrors has a name key", () => {
      renderForm({ serverErrors: { name: ["can't be blank"] } });
      expect(screen.getByText("can't be blank")).toBeInTheDocument();
    });

    it("shows error message under the Price field when serverErrors has price_cents key", () => {
      renderForm({ serverErrors: { price_cents: ["must be greater than 0"] } });
      expect(screen.getByText("must be greater than 0")).toBeInTheDocument();
    });

    it("shows error message under the SKU field when serverErrors has a sku key", () => {
      renderForm({ serverErrors: { sku: ["has already been taken"] } });
      expect(screen.getByText("has already been taken")).toBeInTheDocument();
    });

    it("joins multiple messages for one field with a comma", () => {
      renderForm({ serverErrors: { name: ["is too short", "can't be blank"] } });
      expect(screen.getByText("is too short, can't be blank")).toBeInTheDocument();
    });
  });
});
