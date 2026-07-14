import { act, fireEvent, render, screen } from "@testing-library/react";
import { useEffect } from "react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { mockEditor } from "@lexical/react/LexicalComposerContext";
import { ChatBox } from "../index";
import { CareAppProvider, useCareApp } from "@/features/Chat/CareAppContext";
import { AutocompleteProvider } from "../../AutocompleteContext";
import { List } from "immutable";

function seedText(text) {
  const { $getRoot } = require("lexical");
  $getRoot.mockReturnValue({ getTextContent: jest.fn(() => text), clear: jest.fn(), append: jest.fn() });
}

function flushUpdateListeners() {
  mockEditor.updateListeners.forEach((l) => {
    act(() => l({ editorState: { read: (fn) => fn() } }));
  });
}

function ContextSeeder({ customers, providers, children }) {
  const { setCustomers, setProviders } = useCareApp();
  useEffect(() => {
    if (customers) setCustomers(customers);
    if (providers) setProviders(providers);
  }, []); // eslint-disable-line react-hooks/exhaustive-deps
  return children;
}

describe("ChatBox — date/time picker integration", () => {
  it("renders the date/time picker's ghost hotspot alongside AutocompletePlugin's own ghost text without crashing", () => {
    seedText("book Carl Booking #C1 with Alice Cruz #P1 for ");

    const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <CareAppProvider>
        <ContextSeeder
          customers={new List([{ id: "C1", name: "Carl Booking" }])}
          providers={new List([{ id: "P1", name: "Alice Cruz", availability: "available" }])}
        >
          <AutocompleteProvider>
            <QueryClientProvider client={queryClient}>
              <ChatBox />
            </QueryClientProvider>
          </AutocompleteProvider>
        </ContextSeeder>
      </CareAppProvider>,
    );
    flushUpdateListeners();

    expect(screen.getByLabelText("Pick a date and time")).toBeInTheDocument();
  });

  it("renders the confirmed chip when the line already has a value", () => {
    seedText("book Carl Booking #C1 with Alice Cruz #P1 for 2026-07-15T14:00:00");

    const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <CareAppProvider>
        <ContextSeeder
          customers={new List([{ id: "C1", name: "Carl Booking" }])}
          providers={new List([{ id: "P1", name: "Alice Cruz", availability: "available" }])}
        >
          <AutocompleteProvider>
            <QueryClientProvider client={queryClient}>
              <ChatBox />
            </QueryClientProvider>
          </AutocompleteProvider>
        </ContextSeeder>
      </CareAppProvider>,
    );
    flushUpdateListeners();

    expect(screen.getByText(/Jul 15/)).toBeInTheDocument();
  });

  it("clicking inside the picker panel (e.g. zoom out to pick a date) does not bubble to Pill's focus-on-click handler and close the picker", async () => {
    // Pill's outer container calls focusRef.current() (-> editor.focus()) on
    // click, so blank space in the input pill can be clicked to focus it.
    // The picker's panel is portaled, but React still bubbles its synthetic
    // events through the *component* tree (a documented portal behavior), so
    // without stopping propagation, clicking anything inside the panel would
    // refocus the editor -- and Headless UI's Popover closes itself whenever
    // focus lands somewhere it doesn't recognize as its own button/panel.
    seedText("book Carl Booking #C1 with Alice Cruz #P1 for ");

    const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(
      <CareAppProvider>
        <ContextSeeder
          customers={new List([{ id: "C1", name: "Carl Booking" }])}
          providers={new List([{ id: "P1", name: "Alice Cruz", availability: "available" }])}
        >
          <AutocompleteProvider>
            <QueryClientProvider client={queryClient}>
              <ChatBox />
            </QueryClientProvider>
          </AutocompleteProvider>
        </ContextSeeder>
      </CareAppProvider>,
    );
    flushUpdateListeners();

    mockEditor.focus.mockClear();

    fireEvent.click(await screen.findByText("zoom out to pick a date ↓"));

    expect(mockEditor.focus).not.toHaveBeenCalled();
    expect(screen.getByText("Pick a date")).toBeInTheDocument();
  });
});
