import { act, render, screen, fireEvent } from "@testing-library/react";
import { MemoryRouter, Routes, Route } from "react-router-dom";
import { CareAppProvider } from "../CareAppContext";
import { ChatPage } from "@/pages/ChatPage";
import { QueuePanel } from "../QueuePanel";
import { OrdersPanel } from "../OrdersPanel";
import { ProvidersPanel } from "../ProvidersPanel";
import { AnalyticsPanel } from "../AnalyticsPanel";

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

describe("ChatPage integration with RightRail", () => {
  it("renders Chat and rail on /", () => {
    renderAt("/");
    expect(screen.getByTestId("chat")).toBeInTheDocument();
    expect(
      screen.getByRole("navigation", { name: /chat navigation/i }),
    ).toBeInTheDocument();
  });

  it("shows QueuePanel in the aside when path is /queue", () => {
    renderAt("/queue");
    expect(screen.getByText("Queue")).toBeInTheDocument();
  });

  it("swaps aside content when clicking a different rail icon", () => {
    renderAt("/queue");
    expect(screen.getByText("Queue")).toBeInTheDocument();

    fireEvent.click(screen.getByRole("link", { name: /providers/i }));

    expect(screen.getByText("Providers")).toBeInTheDocument();
    expect(screen.queryByText(/^Queue$/)).not.toBeInTheDocument();
  });

  it("closes aside via close button", () => {
    renderAt("/providers");
    fireEvent.click(screen.getByRole("button", { name: /close panel/i }));
    expect(screen.queryByText(/^Providers$/)).not.toBeInTheDocument();
  });

  it("closes aside on Esc key", () => {
    renderAt("/queue");
    act(() => {
      document.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape" }));
    });
    expect(screen.queryByText(/^Queue$/)).not.toBeInTheDocument();
  });
});
