import { act, render, screen } from "@testing-library/react";
import { useEffect } from "react";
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

    render(
      <CareAppProvider>
        <ContextSeeder
          customers={new List([{ id: "C1", name: "Carl Booking" }])}
          providers={new List([{ id: "P1", name: "Alice Cruz", availability: "available" }])}
        >
          <AutocompleteProvider>
            <ChatBox />
          </AutocompleteProvider>
        </ContextSeeder>
      </CareAppProvider>,
    );
    flushUpdateListeners();

    expect(screen.getByLabelText("Pick a date and time")).toBeInTheDocument();
  });

  it("renders the confirmed chip when the line already has a value", () => {
    seedText("book Carl Booking #C1 with Alice Cruz #P1 for 2026-07-15T14:00:00");

    render(
      <CareAppProvider>
        <ContextSeeder
          customers={new List([{ id: "C1", name: "Carl Booking" }])}
          providers={new List([{ id: "P1", name: "Alice Cruz", availability: "available" }])}
        >
          <AutocompleteProvider>
            <ChatBox />
          </AutocompleteProvider>
        </ContextSeeder>
      </CareAppProvider>,
    );
    flushUpdateListeners();

    expect(screen.getByText(/Jul 15/)).toBeInTheDocument();
  });
});
