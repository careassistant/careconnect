import { render, screen, fireEvent } from "@testing-library/react";
import { List } from "immutable";
import { ProviderList } from "../ProviderList";

const mockNavigate = jest.fn();
jest.mock("react-router-dom", () => ({
  useNavigate: () => mockNavigate,
}));

beforeEach(() => mockNavigate.mockClear());

const PROVIDER_IN_SESSION = {
  id: "p1",
  name: "Theo Christiansen",
  code: "P9R7Y",
  availability: "busy",
  in_progress_queue: {
    position: 2,
    queue_id: "MRXiE",
    customer_full_name: "John",
    customer_code: "CM1YE",
    service: "Haircut",
    in_session_since: "2026-04-05T11:32:45+08:00",
    queue_status: "In session",
  },
};

const PROVIDER_AVAILABLE = {
  id: "p2",
  name: "Zenia Paucek",
  code: "PMWLK",
  availability: "available",
  in_progress_queue: null,
};

function renderList(
  providers = new List([PROVIDER_IN_SESSION, PROVIDER_AVAILABLE]),
) {
  return render(<ProviderList providers={providers} />);
}

describe("ProviderList", () => {
  it("renders In session section first when busy providers exist", () => {
    renderList();
    const sections = screen.getAllByText(/in session|available/i);
    expect(sections[0]).toHaveTextContent("In session");
  });

  it("renders provider names", () => {
    renderList();
    expect(screen.getByText("Theo Christiansen")).toBeInTheDocument();
    expect(screen.getByText("Zenia Paucek")).toBeInTheDocument();
  });

  it("renders provider codes", () => {
    renderList();
    expect(screen.getByText("#P9R7Y")).toBeInTheDocument();
    expect(screen.getByText("#PMWLK")).toBeInTheDocument();
  });

  it("renders current customer on busy providers", () => {
    renderList();
    expect(screen.getByText(/John/)).toBeInTheDocument();
  });

  it("renders service name on busy provider", () => {
    renderList();
    expect(screen.getByText(/Haircut/)).toBeInTheDocument();
  });

  it("renders queue position on busy provider", () => {
    renderList();
    expect(screen.getByText("#2")).toBeInTheDocument();
  });

  it("shows 'Available' status for available providers", () => {
    render(<ProviderList providers={new List([PROVIDER_AVAILABLE])} />);
    expect(screen.getAllByText("Available").length).toBeGreaterThanOrEqual(1);
  });

  it("renders empty state when no providers", () => {
    render(<ProviderList providers={new List([])} />);
    expect(screen.getByText(/no providers on duty/i)).toBeInTheDocument();
  });

  it("navigates to provider page on row click", () => {
    render(<ProviderList providers={new List([PROVIDER_AVAILABLE])} />);
    fireEvent.click(screen.getByText("Zenia Paucek"));
    expect(mockNavigate).toHaveBeenCalledWith("/providers/p2");
  });

  it("does not show In session section when all providers are available", () => {
    render(<ProviderList providers={new List([PROVIDER_AVAILABLE])} />);
    expect(screen.queryByText("In session")).not.toBeInTheDocument();
  });

  it("does not show Available section when all providers are in session", () => {
    render(<ProviderList providers={new List([PROVIDER_IN_SESSION])} />);
    // "Available" appears only as a section header, not as a status row
    const availableSection = screen.queryByText(/^Available$/);
    expect(availableSection).not.toBeInTheDocument();
  });
});
