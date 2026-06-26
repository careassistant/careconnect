import { render, screen, fireEvent } from "@testing-library/react";
import { WorkingHoursPage } from "../WorkingHoursPage";

jest.mock("react-router-dom", () => ({
  useParams: jest.fn(() => ({ id: "P1" })),
}));

jest.mock("@/features/Provider/useProvider", () => ({
  useProviderProfile: jest.fn(),
}));

jest.mock("@/features/Provider/WorkingHours/useWorkingHours", () => ({
  useWorkingHours: jest.fn(),
}));

jest.mock("@/features/Provider/WorkingHours/WorkingHourList", () => ({
  WorkingHourList: ({ workingHours, onEdit }: { workingHours: unknown[]; onEdit: (wh: unknown) => void }) => (
    <div data-testid="wh-list" data-count={workingHours.length}>
      <button onClick={() => onEdit({ id: 1, day: "monday" })}>edit first</button>
    </div>
  ),
}));

jest.mock("@/features/Provider/WorkingHours/WorkingHourForm", () => ({
  WorkingHourForm: ({
    workingHour,
    onSave,
    onCancel,
  }: {
    workingHour: unknown;
    onSave: () => void;
    onCancel: () => void;
  }) => (
    <div data-testid="wh-form" data-editing={workingHour ? "true" : "false"}>
      <button onClick={onSave}>save</button>
      <button onClick={onCancel}>cancel</button>
    </div>
  ),
}));

jest.mock("@/components/catalyst/heading", () => ({
  Heading: ({ children }: { children: React.ReactNode }) => <h1>{children}</h1>,
}));

jest.mock("@/components/catalyst/button", () => ({
  Button: ({
    children,
    href,
    onClick,
  }: {
    children: React.ReactNode;
    href?: string;
    onClick?: () => void;
  }) => (
    <button onClick={onClick}>
      {href ? <a href={href}>{children}</a> : children}
    </button>
  ),
}));

jest.mock("@/components/catalyst/divider", () => ({
  Divider: () => <hr data-testid="divider" />,
}));

const { useProviderProfile } = require("@/features/Provider/useProvider");
const { useWorkingHours } = require("@/features/Provider/WorkingHours/useWorkingHours");

const PROVIDER = { id: "P1", name: "Alice Cruz", code: "P-ABC" };
const HOURS = [
  { id: 1, day: "monday", starts_at: "09:00", ends_at: "17:00", slots: 2 },
  { id: 2, day: "tuesday", starts_at: "09:00", ends_at: "17:00", slots: 2 },
];

beforeEach(() => {
  jest.clearAllMocks();
  useProviderProfile.mockReturnValue({ data: PROVIDER, isLoading: false });
  useWorkingHours.mockReturnValue({ data: HOURS, isLoading: false });
});

describe("WorkingHoursPage", () => {
  it("renders provider name and code with context label", () => {
    render(<WorkingHoursPage />);
    expect(screen.getByText("Alice Cruz")).toBeInTheDocument();
    expect(screen.getByText("P-ABC · Working hours")).toBeInTheDocument();
  });

  it("renders back link to provider dashboard", () => {
    render(<WorkingHoursPage />);
    expect(screen.getByText("‹ Back to dashboard").closest("a")).toHaveAttribute(
      "href",
      "/providers/P1",
    );
  });

  it("renders a divider", () => {
    render(<WorkingHoursPage />);
    expect(screen.getByTestId("divider")).toBeInTheDocument();
  });

  it("shows loading skeleton while profile is loading", () => {
    useProviderProfile.mockReturnValue({ data: undefined, isLoading: true });
    render(<WorkingHoursPage />);
    expect(screen.queryByText("Alice Cruz")).not.toBeInTheDocument();
  });

  it("renders working hour list with all slots", () => {
    render(<WorkingHoursPage />);
    expect(screen.getByTestId("wh-list")).toHaveAttribute("data-count", "2");
  });

  it("shows loading text while working hours are loading", () => {
    useWorkingHours.mockReturnValue({ data: [], isLoading: true });
    render(<WorkingHoursPage />);
    expect(screen.getByText("Loading…")).toBeInTheDocument();
    expect(screen.queryByTestId("wh-list")).not.toBeInTheDocument();
  });

  it("shows the form when Add Slot is clicked", () => {
    render(<WorkingHoursPage />);
    expect(screen.queryByTestId("wh-form")).not.toBeInTheDocument();
    fireEvent.click(screen.getByText("+ Add Slot"));
    expect(screen.getByTestId("wh-form")).toBeInTheDocument();
    expect(screen.getByTestId("wh-form")).toHaveAttribute("data-editing", "false");
  });

  it("shows the form in edit mode when onEdit is triggered", () => {
    render(<WorkingHoursPage />);
    fireEvent.click(screen.getByText("edit first"));
    expect(screen.getByTestId("wh-form")).toHaveAttribute("data-editing", "true");
  });

  it("hides the form on save", () => {
    render(<WorkingHoursPage />);
    fireEvent.click(screen.getByText("+ Add Slot"));
    fireEvent.click(screen.getByText("save"));
    expect(screen.queryByTestId("wh-form")).not.toBeInTheDocument();
  });

  it("hides the form on cancel", () => {
    render(<WorkingHoursPage />);
    fireEvent.click(screen.getByText("+ Add Slot"));
    fireEvent.click(screen.getByText("cancel"));
    expect(screen.queryByTestId("wh-form")).not.toBeInTheDocument();
  });
});
