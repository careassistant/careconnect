import { render, screen } from "@testing-library/react";
import { List } from "immutable";
import { ProviderList } from "../ProviderList";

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

  it("renders current customer on busy providers", () => {
    renderList();
    expect(screen.getByText(/John/)).toBeInTheDocument();
  });

  it("renders empty state when no providers", () => {
    render(<ProviderList providers={new List([])} />);
    expect(screen.getByText(/no providers on duty/i)).toBeInTheDocument();
  });
});
