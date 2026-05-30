import { act, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { Conversation } from "../index";
import { mockVirtualizer } from "@tanstack/react-virtual";

const now = new Date().toISOString();
const messages = [
  { id: 1, role: "ai", text: "Hello there!", time: now },
  { id: 2, role: "user", text: "Hi AI!", time: now },
];

function renderConversation(props = {}) {
  const queryClient = new QueryClient({
    defaultOptions: { queries: { retry: false } },
  });
  if (props.messages) {
    queryClient.setQueryData(["assistant", "messages"], {
      pages: [props.messages],
      pageParams: [0],
    });
  }
  return render(
    <QueryClientProvider client={queryClient}>
      <Conversation thinking={false} {...props} />
    </QueryClientProvider>,
  );
}

describe("Conversation", () => {
  beforeEach(() => {
    jest.clearAllMocks();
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

  it("shows the thinking indicator when thinking is true", () => {
    renderConversation({ thinking: true });
    const dots = document.querySelectorAll(".animate-bounce");
    expect(dots).toHaveLength(3);
  });

  it("hides the thinking indicator when thinking is false", () => {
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

  it("shows a sending indicator with the message text", () => {
    renderConversation({ sending: "Booking appointment..." });
    expect(screen.getByText("Booking appointment...")).toBeInTheDocument();
    const dots = document.querySelectorAll(".animate-bounce");
    expect(dots).toHaveLength(3);
  });

  it("does not show sending indicator when sending is falsy", () => {
    renderConversation();
    expect(
      screen.queryByText("Booking appointment..."),
    ).not.toBeInTheDocument();
  });

  describe("scroll behavior", () => {
    function renderConversationWithClient(msgs = []) {
      const queryClient = new QueryClient({
        defaultOptions: { queries: { retry: false } },
      });
      if (msgs.length > 0) {
        queryClient.setQueryData(["assistant", "messages"], {
          pages: [msgs],
          pageParams: [0],
        });
      }
      render(
        <QueryClientProvider client={queryClient}>
          <Conversation thinking={false} />
        </QueryClientProvider>,
      );
      return queryClient;
    }

    it("scrolls instantly when messages first load on mount", () => {
      renderConversationWithClient(messages);

      const smoothCalls = mockVirtualizer.scrollToIndex.mock.calls.filter(
        ([, opts]) => opts?.behavior === "smooth",
      );
      expect(smoothCalls).toHaveLength(0);
    });

    it("scrolls smoothly when a new message arrives after initial load", async () => {
      const newMessage = { id: 3, role: "ai", text: "Follow-up", time: new Date().toISOString() };
      const queryClient = renderConversationWithClient(messages);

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
