import { act, render, screen, waitFor } from "@testing-library/react";
import { createRef } from "react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { Conversation } from "../index";
import { mockVirtualizer } from "@tanstack/react-virtual";
import { useCareApp } from "../../CareAppContext";
import { useAutocompleteSuggestions } from "../../AutocompleteContext";

jest.mock("../../CareAppContext", () => ({
  useCareApp: jest.fn(() => ({
    thinking: false,
    sending: null,
    ephemeralMsg: null,
  })),
}));

jest.mock("../../AutocompleteContext", () => ({
  useAutocompleteSuggestions: jest.fn(() => ({ suggestions: [], setSuggestions: jest.fn() })),
}));

const now = new Date().toISOString();
const messages = [
  { id: 1, role: "ai", text: "Hello there!", time: now },
  { id: 2, role: "user", text: "Hi AI!", time: now },
];

function makeQueryClient(msgs) {
  const queryClient = new QueryClient({
    defaultOptions: { queries: { retry: false } },
  });
  if (msgs) {
    queryClient.setQueryData(["assistant", "messages"], {
      pages: [msgs],
      pageParams: [0],
    });
  }
  return queryClient;
}

function renderConversation({ messages: msgs, ref, ...contextOverrides } = {}) {
  if (Object.keys(contextOverrides).length > 0) {
    useCareApp.mockReturnValue({ thinking: false, sending: null, ephemeralMsg: null, ...contextOverrides });
  }
  const queryClient = makeQueryClient(msgs);
  return {
    queryClient,
    ...render(
      <QueryClientProvider client={queryClient}>
        <Conversation ref={ref} />
      </QueryClientProvider>,
    ),
  };
}

describe("Conversation", () => {
  beforeEach(() => {
    jest.clearAllMocks();
    useCareApp.mockReturnValue({ thinking: false, sending: null, ephemeralMsg: null });
    mockVirtualizer.getVirtualItems.mockReturnValue([]);
    mockVirtualizer.getTotalSize.mockReturnValue(0);
  });

  it("renders without crashing when messages is empty", () => {
    renderConversation();
  });

  it("renders virtual items from the virtualizer", () => {
    mockVirtualizer.getVirtualItems.mockReturnValue([
      { key: 1, index: 0, start: 0 },
      { key: 2, index: 1, start: 80 },
    ]);
    mockVirtualizer.getTotalSize.mockReturnValue(160);

    renderConversation({ messages });

    expect(screen.getByText("Hello there!")).toBeInTheDocument();
    expect(screen.getByText("Hi AI!")).toBeInTheDocument();
  });

  it("shows the thinking indicator when thinking is true in context", () => {
    renderConversation({ thinking: true });
    const dots = document.querySelectorAll(".animate-bounce");
    expect(dots).toHaveLength(3);
  });

  it("hides the thinking indicator when thinking is false in context", () => {
    renderConversation({ thinking: false });
    const dots = document.querySelectorAll(".animate-bounce");
    expect(dots).toHaveLength(0);
  });

  it("renders ai messages with AIMessage component", () => {
    mockVirtualizer.getVirtualItems.mockReturnValue([
      { key: 1, index: 0, start: 0 },
    ]);

    renderConversation({ messages: [messages[0]] });
    expect(screen.getByText("Hello there!")).toBeInTheDocument();
    expect(screen.getByText(/ago|just now/i)).toBeInTheDocument();
  });

  it("renders user messages with UserMessage component", () => {
    mockVirtualizer.getVirtualItems.mockReturnValue([
      { key: 2, index: 0, start: 0 },
    ]);

    renderConversation({ messages: [messages[1]] });
    expect(screen.getByText("Hi AI!")).toBeInTheDocument();
  });

  it("shows a sending indicator with the message text from context", () => {
    renderConversation({ sending: "Booking appointment..." });
    expect(screen.getByText("Booking appointment...")).toBeInTheDocument();
    const dots = document.querySelectorAll(".animate-bounce");
    expect(dots).toHaveLength(3);
  });

  it("does not show sending indicator when sending is null in context", () => {
    renderConversation();
    expect(screen.queryByText("Booking appointment...")).not.toBeInTheDocument();
  });

  describe("ephemeralMsg from context", () => {
    it("renders an ephemeral message when ephemeralMsg is set", () => {
      const msg = { id: 99, role: "ai", text: "Processing...", content: { status: "ephemeral" } };
      renderConversation({ ephemeralMsg: msg });
      expect(screen.getByText("Processing...")).toBeInTheDocument();
    });

    it("does not render ephemeral section when ephemeralMsg is null", () => {
      renderConversation({ ephemeralMsg: null, thinking: false, sending: null });
      expect(screen.queryByText("Processing...")).not.toBeInTheDocument();
    });
  });

  describe("addMessage via ref", () => {
    it("appends a non-ephemeral message to the query cache", () => {
      const ref = createRef();
      const { queryClient } = renderConversation({ messages, ref });

      act(() => {
        ref.current.addMessage({ id: 3, role: "ai", text: "New reply", time: now });
      });

      const cached = queryClient.getQueryData(["assistant", "messages"]);
      const allMessages = cached.pages.flat();
      expect(allMessages.some((m) => m.text === "New reply")).toBe(true);
    });

    it("does not append an ephemeral message to the query cache", () => {
      const ref = createRef();
      const { queryClient } = renderConversation({ messages, ref });

      act(() => {
        ref.current.addMessage({ id: 100, role: "ai", text: "ephemeral text", content: { status: "ephemeral" } });
      });

      const cached = queryClient.getQueryData(["assistant", "messages"]);
      const allMessages = cached.pages.flat();
      expect(allMessages.some((m) => m.text === "ephemeral text")).toBe(false);
    });
  });

  describe("setSuggestions cleared on activity", () => {
    it("calls setSuggestions([]) when thinking becomes true", () => {
      const setSuggestions = jest.fn();
      useAutocompleteSuggestions.mockReturnValue({ suggestions: [], setSuggestions });
      renderConversation({ thinking: true });
      expect(setSuggestions).toHaveBeenCalledWith([]);
    });

    it("calls setSuggestions([]) when sending is set", () => {
      const setSuggestions = jest.fn();
      useAutocompleteSuggestions.mockReturnValue({ suggestions: [], setSuggestions });
      renderConversation({ sending: "Queuing customer..." });
      expect(setSuggestions).toHaveBeenCalledWith([]);
    });

    it("calls setSuggestions([]) when ephemeralMsg is set", () => {
      const setSuggestions = jest.fn();
      useAutocompleteSuggestions.mockReturnValue({ suggestions: [], setSuggestions });
      const msg = { id: 1, role: "ai", text: "Still working…", content: { status: "ephemeral" } };
      renderConversation({ ephemeralMsg: msg });
      expect(setSuggestions).toHaveBeenCalledWith([]);
    });

    it("does not call setSuggestions([]) when all three are falsy", () => {
      const setSuggestions = jest.fn();
      useAutocompleteSuggestions.mockReturnValue({ suggestions: [], setSuggestions });
      renderConversation({ thinking: false, sending: null, ephemeralMsg: null });
      expect(setSuggestions).not.toHaveBeenCalledWith([]);
    });
  });

  describe("scroll behavior", () => {
    it("scrolls instantly when messages first load on mount", () => {
      renderConversation({ messages });

      const smoothCalls = mockVirtualizer.scrollToIndex.mock.calls.filter(
        ([, opts]) => opts?.behavior === "smooth",
      );
      expect(smoothCalls).toHaveLength(0);
    });

    it("scrolls smoothly when a new message arrives after initial load", async () => {
      const newMessage = { id: 3, role: "ai", text: "Follow-up", time: new Date().toISOString() };
      const { queryClient } = renderConversation({ messages });

      mockVirtualizer.scrollToIndex.mockClear();

      act(() => {
        queryClient.setQueryData(["assistant", "messages"], (old) => {
          const pages = [...old.pages];
          pages[pages.length - 1] = [...pages[pages.length - 1], newMessage];
          return { ...old, pages };
        });
      });

      await waitFor(() => {
        expect(mockVirtualizer.scrollToIndex).toHaveBeenCalledWith(
          expect.any(Number),
          expect.objectContaining({ behavior: "smooth" }),
        );
      });
    });
  });
});
