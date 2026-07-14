import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { CustomerForm } from "../CustomerForm";

describe("CustomerForm", () => {
  it("disables submit and shows an error when neither email nor phone is filled", async () => {
    const handleSubmit = jest.fn();
    render(
      <CustomerForm
        onSubmit={handleSubmit}
        isSubmitting={false}
        onCancel={jest.fn()}
      />,
    );

    const user = userEvent.setup();
    await user.type(screen.getByLabelText("Name"), "Maria Santos");

    expect(
      screen.getByRole("button", { name: "Save Customer" }),
    ).toBeDisabled();
    expect(
      screen.getByText(/enter an email or phone number/i),
    ).toBeInTheDocument();
  });

  it("enables submit and calls onSubmit with form values once an email is filled", async () => {
    const handleSubmit = jest.fn();
    render(
      <CustomerForm
        onSubmit={handleSubmit}
        isSubmitting={false}
        onCancel={jest.fn()}
      />,
    );

    const user = userEvent.setup();
    await user.type(screen.getByLabelText("Name"), "Maria Santos");
    await user.type(screen.getByLabelText("Email"), "maria@example.com");

    const submit = screen.getByRole("button", { name: "Save Customer" });
    expect(submit).not.toBeDisabled();
    await user.click(submit);

    expect(handleSubmit).toHaveBeenCalledWith(
      expect.objectContaining({
        name: "Maria Santos",
        email: "maria@example.com",
      }),
    );
  });

  it("pre-fills fields from defaultValues", () => {
    render(
      <CustomerForm
        defaultValues={{ name: "Jane Cruz", email: "jane@x.com" }}
        onSubmit={jest.fn()}
        isSubmitting={false}
        onCancel={jest.fn()}
      />,
    );

    expect(screen.getByLabelText("Name")).toHaveValue("Jane Cruz");
    expect(screen.getByLabelText("Email")).toHaveValue("jane@x.com");
  });
});
