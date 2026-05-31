import { render, screen } from "@testing-library/react";
import { Chat } from "../index";
import * as CareApp from "../CareAppContext";

jest.mock("../Box", () => ({ ChatBox: () => <div data-testid="chatbox" /> }));
jest.mock("../Conversation", () => ({
  Conversation: () => <div data-testid="conversation" />,
}));

function mockCareApp(overrides = {}) {
  jest.spyOn(CareApp, "useCareApp").mockReturnValue({
    perform: jest.fn(),
    addBroadcastListener: jest.fn(() => () => {}),
    cashier: null,
    currency: "PHP",
    account: {
      id: 'id',
      name: 'name'
    },
    ...overrides,
  });
}

describe("Chat cashier gate", () => {
  beforeEach(() => jest.clearAllMocks());

  it("shows the check-in modal when there is no open cashier", () => {
    mockCareApp({ cashier: null });
    render(<Chat />);
    expect(screen.getByText(/start your day/i)).toBeInTheDocument();
  });

  it("shows the cashier bar and no check-in modal when a cashier is open", () => {
    mockCareApp({
      cashier: {
        name: "Maria",
        state: "open",
        opening_cash: { cents: 200000, currency_iso: "PHP" },
      }
    });
    render(<Chat />);
    expect(screen.queryByText(/start your day/i)).not.toBeInTheDocument();
    expect(screen.getByText(/Maria/)).toBeInTheDocument();
  });
});
