import { render, screen, fireEvent, waitFor } from "@testing-library/react";
import { ServiceForm } from "../ServiceForm";

function renderForm(overrides: Partial<React.ComponentProps<typeof ServiceForm>> = {}) {
  const props = {
    onSubmit: jest.fn(),
    isSubmitting: false,
    onCancel: jest.fn(),
    ...overrides,
  };
  return { ...render(<ServiceForm {...props} />), ...props };
}

describe("ServiceForm", () => {
  it("renders Name, Description, Price, Status, Commission Rate, and Max Commission Rate fields", () => {
    renderForm();
    expect(screen.getByLabelText(/name/i)).toBeInTheDocument();
    expect(screen.getByLabelText(/description/i)).toBeInTheDocument();
    expect(screen.getByLabelText(/price/i)).toBeInTheDocument();
    expect(screen.getByLabelText(/status/i)).toBeInTheDocument();
    expect(screen.getByLabelText(/^commission rate/i)).toBeInTheDocument();
    expect(screen.getByLabelText(/max commission rate/i)).toBeInTheDocument();
  });

  it("calls onSubmit with price_cents converted from peso input", async () => {
    const { onSubmit } = renderForm();

    fireEvent.change(screen.getByLabelText(/^name/i), { target: { value: "Deep Tissue" } });
    fireEvent.change(screen.getByLabelText(/price/i), { target: { value: "350" } });
    fireEvent.click(screen.getByRole("button", { name: /save service/i }));

    await waitFor(() => {
      expect(onSubmit).toHaveBeenCalledWith(
        expect.objectContaining({ name: "Deep Tissue", price_cents: 35000 }),
      );
    });
  });

  it("calls onCancel when Cancel is clicked", () => {
    const { onCancel } = renderForm();
    fireEvent.click(screen.getByRole("button", { name: /cancel/i }));
    expect(onCancel).toHaveBeenCalled();
  });

  it("populates fields from defaultValues in edit mode", () => {
    renderForm({
      defaultValues: {
        id: 1, code: "SVC-1", name: "Old Name", description: "desc",
        price_cents: 50000, status: "available",
        commission_rate: 25, max_commission_rate: 35,
      },
    });
    expect(screen.getByLabelText(/^name/i)).toHaveValue("Old Name");
    expect(screen.getByLabelText(/price/i)).toHaveValue(500);
  });

  it("shows 'Saving…' text when isSubmitting", () => {
    renderForm({ isSubmitting: true });
    expect(screen.getByRole("button", { name: /saving/i })).toBeDisabled();
  });
});
