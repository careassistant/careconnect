import { act, render, screen, fireEvent } from "@testing-library/react";
import { MemoryRouter, Routes, Route } from "react-router-dom";
import { CareAppProvider } from "../CareAppContext";
import { ChatPage } from "@/pages/ChatPage";
import { QueuePanel } from "../QueuePanel";
import { OrdersPanel } from "../OrdersPanel";
import { ProvidersPanel } from "../ProvidersPanel";
import { AnalyticsPanel } from "../AnalyticsPanel";
import { mockConsumer } from "@rails/actioncable";

jest.mock("@/features/Chat", () => ({
  Chat: () => <div data-testid="chat">chat</div>,
}));

function renderAt(initialPath) {
  return render(
    <MemoryRouter initialEntries={[initialPath]}>
      <CareAppProvider>
        <Routes>
          <Route path="/" element={<ChatPage />}>
            <Route path="queue" element={<QueuePanel />} />
            <Route path="register" element={<OrdersPanel />} />
            <Route path="providers" element={<ProvidersPanel />} />
            <Route path="analytics" element={<AnalyticsPanel />} />
          </Route>
        </Routes>
      </CareAppProvider>
    </MemoryRouter>,
  );
}

function getCapturedHandler() {
  return mockConsumer.subscriptions.create.mock.calls[0][1];
}

const defaultAccount = { id: 1, name: "Test User" };
const defaultCashier = {
  id: 1,
  name: "Jane",
  opening_cash: { cents: 0, currency_iso: "PHP" },
  invoices_total: { cents: 0, currency_iso: "PHP" },
};

function simulateReady() {
  act(() => getCapturedHandler().received({ account: defaultAccount }));
  act(() => getCapturedHandler().received({ cashier: defaultCashier }));
}

describe("ChatPage integration with RightRail", () => {
  beforeEach(() => jest.clearAllMocks());

  describe("connecting state (no account yet)", () => {
    it("shows the Connecting… dialog", () => {
      renderAt("/");
      expect(screen.getByText("Connecting…")).toBeInTheDocument();
    });

    it("shows a loading spinner", () => {
      renderAt("/");
      expect(document.querySelector(".animate-spin")).toBeInTheDocument();
    });

    it("hides Chat while connecting", () => {
      renderAt("/");
      expect(screen.queryByTestId("chat")).not.toBeInTheDocument();
    });
  });

  it("renders Chat and rail once account and cashier are received", () => {
    renderAt("/");
    simulateReady();
    expect(screen.getByTestId("chat")).toBeInTheDocument();
    expect(
      screen.getByRole("navigation", { name: /chat navigation/i }),
    ).toBeInTheDocument();
  });

  it("shows QueuePanel in the aside when path is /queue", () => {
    renderAt("/queue");
    simulateReady();
    expect(screen.getByText("Queue")).toBeInTheDocument();
  });

  it("swaps aside content when clicking a different rail icon", () => {
    renderAt("/queue");
    simulateReady();
    expect(screen.getByText("Queue")).toBeInTheDocument();

    fireEvent.click(screen.getByRole("link", { name: /providers/i }));

    expect(screen.getByText("Providers")).toBeInTheDocument();
    expect(screen.queryByText(/^Queue$/)).not.toBeInTheDocument();
  });

  it("closes aside via close button", () => {
    renderAt("/providers");
    simulateReady();
    fireEvent.click(screen.getByRole("button", { name: /close panel/i }));
    expect(screen.queryByText(/^Providers$/)).not.toBeInTheDocument();
  });

  it("closes aside on Esc key", () => {
    renderAt("/queue");
    simulateReady();
    act(() => {
      document.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape" }));
    });
    expect(screen.queryByText(/^Queue$/)).not.toBeInTheDocument();
  });

  describe("checkin gating", () => {
    it("shows CheckinCard and hides Chat when account is received but cashier is not", () => {
      renderAt("/");
      act(() => getCapturedHandler().received({ account: defaultAccount }));
      expect(screen.getByText(/start your day/i)).toBeInTheDocument();
      expect(screen.queryByTestId("chat")).not.toBeInTheDocument();
    });

    it("hides CheckinCard and shows Chat once cashier is received", () => {
      renderAt("/");
      act(() => getCapturedHandler().received({ account: defaultAccount }));
      act(() => getCapturedHandler().received({ cashier: defaultCashier }));
      expect(screen.queryByText(/start your day/i)).not.toBeInTheDocument();
      expect(screen.getByTestId("chat")).toBeInTheDocument();
    });

    it("hides the outlet aside when CheckinCard is showing", () => {
      renderAt("/queue");
      act(() => getCapturedHandler().received({ account: defaultAccount }));
      expect(screen.queryByText("Queue")).not.toBeInTheDocument();
    });

    it("shows the outlet aside once cashier is received", () => {
      renderAt("/queue");
      act(() => getCapturedHandler().received({ account: defaultAccount }));
      act(() => getCapturedHandler().received({ cashier: defaultCashier }));
      expect(screen.getByText("Queue")).toBeInTheDocument();
    });
  });
});
