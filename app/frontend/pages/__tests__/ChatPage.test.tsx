import { render, screen } from "@testing-library/react";
import { ChatPage } from "../ChatPage";

// Mock react-router-dom so we control useOutlet and Outlet without a real Router
jest.mock("react-router-dom", () => ({
  useOutlet: jest.fn(),
  Outlet: () => <div data-testid="outlet-content">outlet</div>,
}));

jest.mock("@/features/Chat", () => ({
  Chat: ({ outlet }: { outlet: unknown }) => (
    <div data-testid="chat" data-has-outlet={outlet ? "true" : "false"}>
      chat
    </div>
  ),
}));

jest.mock("@/features/Chat/CareAppContext", () => ({
  useCareApp: jest.fn(),
}));

jest.mock("@/features/Chat/RightRail", () => ({
  RightRail: () => <div data-testid="right-rail">right rail</div>,
}));

jest.mock("@/components/catalyst/dialog", () => ({
  Dialog: ({
    children,
    open,
  }: {
    children: React.ReactNode;
    open: boolean;
  }) =>
    open ? <div role="dialog">{children}</div> : null,
  DialogTitle: ({ children }: { children: React.ReactNode }) => (
    <h2>{children}</h2>
  ),
  DialogBody: ({ children }: { children: React.ReactNode }) => (
    <div>{children}</div>
  ),
}));

// Pull in the mocked modules so tests can configure return values
const { useOutlet } = require("react-router-dom");
const { useCareApp } = require("@/features/Chat/CareAppContext");

describe("ChatPage", () => {
  beforeEach(() => {
    jest.clearAllMocks();
  });

  describe("loading state — no account", () => {
    beforeEach(() => {
      useCareApp.mockReturnValue({ account: null });
      useOutlet.mockReturnValue(null);
    });

    it("renders the Connecting… dialog", () => {
      render(<ChatPage />);
      expect(screen.getByRole("dialog")).toBeInTheDocument();
      expect(screen.getByText("Connecting…")).toBeInTheDocument();
    });

    it("shows the waiting message", () => {
      render(<ChatPage />);
      expect(
        screen.getByText("Establishing connection, please wait…"),
      ).toBeInTheDocument();
    });

    it("shows a spinner", () => {
      render(<ChatPage />);
      // eslint-disable-next-line testing-library/no-node-access
      expect(document.querySelector(".animate-spin")).toBeInTheDocument();
    });

    it("does not render Chat", () => {
      render(<ChatPage />);
      expect(screen.queryByTestId("chat")).not.toBeInTheDocument();
    });

    it("does not render RightRail", () => {
      render(<ChatPage />);
      expect(screen.queryByTestId("right-rail")).not.toBeInTheDocument();
    });
  });

  describe("authenticated state — no outlet", () => {
    beforeEach(() => {
      useCareApp.mockReturnValue({ account: { id: 1, name: "Test User" } });
      useOutlet.mockReturnValue(null);
    });

    it("does not show the Connecting… dialog", () => {
      render(<ChatPage />);
      expect(screen.queryByRole("dialog")).not.toBeInTheDocument();
    });

    it("renders Chat", () => {
      render(<ChatPage />);
      expect(screen.getByTestId("chat")).toBeInTheDocument();
    });

    it("renders RightRail", () => {
      render(<ChatPage />);
      expect(screen.getByTestId("right-rail")).toBeInTheDocument();
    });

    it("does not render the aside sidebar when there is no outlet", () => {
      render(<ChatPage />);
      expect(screen.queryByRole("complementary")).not.toBeInTheDocument();
    });

    it("passes a falsy outlet prop to Chat", () => {
      render(<ChatPage />);
      expect(screen.getByTestId("chat")).toHaveAttribute(
        "data-has-outlet",
        "false",
      );
    });
  });

  describe("authenticated state — with outlet", () => {
    beforeEach(() => {
      useCareApp.mockReturnValue({ account: { id: 1, name: "Test User" } });
      // useOutlet returns a truthy element to simulate an active child route
      useOutlet.mockReturnValue(<div>active panel</div>);
    });

    it("renders Chat", () => {
      render(<ChatPage />);
      expect(screen.getByTestId("chat")).toBeInTheDocument();
    });

    it("passes a truthy outlet prop to Chat", () => {
      render(<ChatPage />);
      expect(screen.getByTestId("chat")).toHaveAttribute(
        "data-has-outlet",
        "true",
      );
    });

    it("renders the aside sidebar", () => {
      render(<ChatPage />);
      expect(screen.getByRole("complementary")).toBeInTheDocument();
    });

    it("renders Outlet inside the aside sidebar", () => {
      render(<ChatPage />);
      const aside = screen.getByRole("complementary");
      expect(aside).toContainElement(screen.getByTestId("outlet-content"));
    });

    it("renders RightRail", () => {
      render(<ChatPage />);
      expect(screen.getByTestId("right-rail")).toBeInTheDocument();
    });

    it("does not show the Connecting… dialog", () => {
      render(<ChatPage />);
      expect(screen.queryByRole("dialog")).not.toBeInTheDocument();
    });
  });
});
