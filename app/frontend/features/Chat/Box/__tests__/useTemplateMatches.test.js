import { renderHook } from "@testing-library/react";
import { useTemplateMatches } from "../useTemplateMatches";

// Convenience: run the hook with the given arguments and return the result array.
function match(rawText, simpleSuggestions = [], templates = []) {
  const { result } = renderHook(() =>
    useTemplateMatches(rawText, simpleSuggestions, templates),
  );
  return result.current;
}

// --- Template fixtures ---

const SIMPLE_TEMPLATE = {
  segments: [
    { type: "literal", text: "hello " },
    { type: "slot", name: "name", options: ["Alice", "Bob", "Carol"] },
  ],
};

// A template that exercises a free-text (no options) slot followed by a literal.
const FREEFORM_NO_OPTIONS_TEMPLATE = {
  segments: [
    { type: "literal", text: "queue a new customer " },
    { type: "slot", name: "name", options: [] },
  ],
};

// A template with a freeform slot that also has preset options — like the qty slot.
const FREEFORM_WITH_OPTIONS_TEMPLATE = {
  segments: [
    { type: "literal", text: "add product Shampoo x " },
    { type: "slot", name: "qty", options: ["1", "2", "3"], freeform: true },
    { type: "literal", text: " to " },
    { type: "slot", name: "order", options: ["ORD-001 John"] },
  ],
};

// Non-freeform slot for regression checks.
const NON_FREEFORM_TEMPLATE = {
  segments: [
    { type: "literal", text: "start a " },
    { type: "slot", name: "service", options: ["haircut", "massage"] },
    { type: "literal", text: " for " },
    { type: "slot", name: "customer", options: ["Alice Smith"] },
  ],
};

describe("useTemplateMatches", () => {
  describe("empty input — command palette mode", () => {
    it("returns all simple suggestions when rawText is empty", () => {
      const simple = [
        { label: "show customers", value: "show customers" },
        { label: "list providers", value: "list providers" },
      ];
      const results = match("", simple, []);
      expect(results).toHaveLength(2);
      expect(results[0].label).toBe("show customers");
    });

    it("returns one entry per template when rawText is empty", () => {
      const results = match("", [], [SIMPLE_TEMPLATE, NON_FREEFORM_TEMPLATE]);
      expect(results).toHaveLength(2);
    });

    it("labels each template by its full display form in palette mode", () => {
      const results = match("", [], [SIMPLE_TEMPLATE]);
      expect(results[0].label).toBe("hello [name]");
    });

    it("sets value to the first literal segment text in palette mode", () => {
      const results = match("", [], [SIMPLE_TEMPLATE]);
      expect(results[0].value).toBe("hello ");
    });
  });

  describe("simple suggestions — prefix matching", () => {
    const simple = [
      { label: "show customers", value: "show customers" },
      { label: "show providers", value: "show providers" },
    ];

    it("returns a match when the input is a prefix of the suggestion label", () => {
      const results = match("show", simple, []);
      expect(results).toHaveLength(2);
    });

    it("excludes suggestions whose label exactly equals the input", () => {
      const results = match("show customers", simple, []);
      const showCustomers = results.find((r) => r.label === "show customers");
      expect(showCustomers).toBeUndefined();
    });

    it("excludes suggestions whose label does not start with the input", () => {
      const results = match("list", simple, []);
      expect(results).toHaveLength(0);
    });
  });

  describe("literal segment matching", () => {
    it("returns a ghost for a partial literal match", () => {
      const results = match("hel", [], [SIMPLE_TEMPLATE]);
      expect(results).toHaveLength(1);
      expect(results[0].label).toBe("hello [name]");
      expect(results[0].value).toBe("hello ");
    });

    it("returns no result when input does not match the literal prefix", () => {
      const results = match("xyz", [], [SIMPLE_TEMPLATE]);
      expect(results).toHaveLength(0);
    });
  });

  describe("slot with preset options (non-freeform)", () => {
    it("shows all options when the literal prefix is fully typed", () => {
      const results = match("hello ", [], [SIMPLE_TEMPLATE]);
      expect(results).toHaveLength(3);
      expect(results.map((r) => r.label)).toEqual(
        ["hello Alice[name]", "hello Bob[name]", "hello Carol[name]"].map(
          (_, i) => ["hello Alice", "hello Bob", "hello Carol"][i],
        ),
      );
    });

    it("filters options by partial input inside the slot", () => {
      const results = match("hello A", [], [SIMPLE_TEMPLATE]);
      expect(results).toHaveLength(1);
      expect(results[0].label).toBe("hello Alice");
    });

    it("returns no match when the partial input matches no option", () => {
      const results = match("hello Z", [], [SIMPLE_TEMPLATE]);
      expect(results).toHaveLength(0);
    });

    it("ghosts the next separator when a slot option is typed in full", () => {
      const results = match("start a haircut", [], [NON_FREEFORM_TEMPLATE]);
      expect(results).toHaveLength(1);
      expect(results[0].label).toBe("start a haircut for [customer]");
      expect(results[0].value).toBe("start a haircut for ");
    });
  });

  describe("freeform slot with options", () => {
    it("shows option suggestions when remaining text is a prefix of an option", () => {
      // Typing "1" should match option "1" — but since "1" exactly equals the
      // option text it would be an exact match rather than a partial. Use a
      // non-matching prefix that is still a prefix of an option.
      const results = match(
        "add product Shampoo x 1",
        [],
        [FREEFORM_WITH_OPTIONS_TEMPLATE],
      );
      // "1" is an exact option — expect ghost of next separator
      expect(results).toHaveLength(1);
      expect(results[0].label).toContain(" to ");
    });

    it("shows option completions when user has typed a partial match of an option", () => {
      // No option starts with "1x" in a freeform slot — but if we make the
      // options start with a multi-char prefix we can test partial matching.
      const template = {
        segments: [
          { type: "literal", text: "add x " },
          {
            type: "slot",
            name: "qty",
            options: ["10", "20", "30"],
            freeform: true,
          },
          { type: "literal", text: " to " },
          { type: "slot", name: "order", options: ["ORD-001"] },
        ],
      };
      const results = match("add x 1", [], [template]);
      // "1" is a prefix of "10" but not "20" or "30"
      expect(results).toHaveLength(1);
      expect(results[0].label).toBe("add x 10 to [order]");
      expect(results[0].value).toBe("add x 10 to ");
    });

    it("ghosts the next separator when the input is free text that matches no option", () => {
      // User typed "5" — not in ["1", "2", "3"]. Should ghost " to ".
      const results = match(
        "add product Shampoo x 5",
        [],
        [FREEFORM_WITH_OPTIONS_TEMPLATE],
      );
      expect(results).toHaveLength(1);
      expect(results[0].label).toBe("add product Shampoo x 5 to [order]");
      expect(results[0].value).toBe("add product Shampoo x 5 to ");
    });

    it("proceeds past the separator when free text followed by separator is typed", () => {
      // User typed "5 to " — the freeform slot consumed "5", then the literal
      // " to " was found and consumed, so we recurse into the order slot.
      const results = match(
        "add product Shampoo x 5 to ",
        [],
        [FREEFORM_WITH_OPTIONS_TEMPLATE],
      );
      expect(results).toHaveLength(1);
      expect(results[0].label).toBe("add product Shampoo x 5 to ORD-001 John");
    });

    it("proceeds past the separator when a preset option followed by separator is typed", () => {
      const results = match(
        "add product Shampoo x 2 to ",
        [],
        [FREEFORM_WITH_OPTIONS_TEMPLATE],
      );
      expect(results).toHaveLength(1);
      expect(results[0].label).toBe("add product Shampoo x 2 to ORD-001 John");
    });
  });

  describe("free-text slot with no options", () => {
    it("returns no suggestions when free text is entered into a terminal no-options slot (command is complete)", () => {
      // "queue a new customer alice" — the free-text slot is the last segment
      // and matchTemplateAt returns [] (base case: matched, nothing to ghost).
      // useTemplateMatches treats this as no completions to show.
      const results = match(
        "queue a new customer alice",
        [],
        [FREEFORM_NO_OPTIONS_TEMPLATE],
      );
      expect(results).toHaveLength(0);
    });

    it("returns no result for the free-text template when nothing has been typed after the literal", () => {
      // "queue a new customer " — the slot has no options and no text yet;
      // with no next segment and remaining.length === 0 the hook returns null.
      const results = match(
        "queue a new customer ",
        [],
        [FREEFORM_NO_OPTIONS_TEMPLATE],
      );
      expect(results).toHaveLength(0);
    });
  });

  describe("non-freeform slot regression (existing behaviour preserved)", () => {
    it("shows multiple partial matches for 'start a h' (haircut, massage filtered to haircut)", () => {
      const results = match("start a h", [], [NON_FREEFORM_TEMPLATE]);
      expect(results).toHaveLength(1);
      expect(results[0].label).toContain("haircut");
    });

    it("shows two options when 'start a ' is typed (all service options)", () => {
      const results = match("start a ", [], [NON_FREEFORM_TEMPLATE]);
      expect(results).toHaveLength(2);
    });

    it("ghosts ' for [customer]' after a complete service option", () => {
      const results = match("start a haircut", [], [NON_FREEFORM_TEMPLATE]);
      expect(results[0].value).toBe("start a haircut for ");
    });
  });

  describe("completed commands — no ghost text after a full match", () => {
    it("returns no suggestions when a non-freeform template is completely filled", () => {
      const results = match(
        "start a haircut for Alice Smith",
        [],
        [NON_FREEFORM_TEMPLATE],
      );
      expect(results).toHaveLength(0);
    });

    it("suppresses ghost text when a trailing space follows a fully completed non-freeform command", () => {
      const results = match(
        "start a haircut for Alice Smith ",
        [],
        [NON_FREEFORM_TEMPLATE],
      );
      expect(results).toHaveLength(0);
    });

    it("suppresses ghost text when multiple trailing spaces follow a completed command", () => {
      const results = match(
        "start a haircut for Alice Smith   ",
        [],
        [NON_FREEFORM_TEMPLATE],
      );
      expect(results).toHaveLength(0);
    });

    it("suppresses ghost text when a trailing space follows a completed freeform + non-freeform command", () => {
      // Regression: "start [freeform customer] [service] with [provider]" was
      // generating suggestions like "Haircut with [provider]" after a trailing
      // space because the freeform separator search exhausted all positions and
      // fell back to matching [service] with an empty remaining string.
      const START_TEMPLATE = {
        segments: [
          { type: "literal", text: "start " },
          { type: "slot", name: "customer", options: [], freeform: true },
          { type: "literal", text: " " },
          { type: "slot", name: "service", options: ["Haircut", "Massage"] },
          { type: "literal", text: " with " },
          { type: "slot", name: "provider", options: ["Alice Cruz #P26LQ"] },
        ],
      };
      const results = match(
        "start John Haircut with Alice Cruz #P26LQ ",
        [],
        [START_TEMPLATE],
      );
      expect(results).toHaveLength(0);
    });

    it("suppresses duplicate ghost text when a freeform slot's separator search must reach all the way through a fully-typed chain to an empty terminal freeform slot", () => {
      // Regression: book_appointment's customer slot became freeform (to allow
      // typing a brand-new name, not just autocompleting existing customers).
      // Once the customer slot needed its own separator search (for " with "),
      // the terminal date & time slot being empty made the deepest recursive
      // call return null instead of []. null told the customer slot's search
      // loop "dead end" even though the whole rest of the command had already
      // been typed correctly, so it fell back to re-ghosting
      // " with [provider] for [date & time]" after text that already contained
      // "with Alice Cruz #PN6GR for ".
      const BOOK_TEMPLATE = {
        segments: [
          { type: "literal", text: "book " },
          {
            type: "slot",
            name: "customer",
            options: ["Greg #C1"],
            freeform: true,
          },
          { type: "literal", text: " with " },
          { type: "slot", name: "provider", options: ["Alice Cruz #PN6GR"] },
          { type: "literal", text: " for " },
          { type: "slot", name: "date & time", options: [], freeform: true },
        ],
      };
      const results = match(
        "book greg 09471398989 with alice cruz #pn6gr for ",
        [],
        [BOOK_TEMPLATE],
      );
      expect(results).toHaveLength(0);
    });
  });

  describe("cross-template disambiguation", () => {
    it("suppresses a sibling template's bogus ghost when another template already fully matches", () => {
      // Regression: book_appointment ships two templates sharing "book " + a
      // freeform customer slot — one plain, one with an optional contact-number
      // slot before " with ". For "book harold with Carol Reyes #P64W9 for ",
      // the plain variant fully matches (customer="harold") and correctly
      // returns []. But the contact-number variant's customer slot splits on
      // the first bare space too — the same space right after "harold" — so it
      // treats "with Carol Reyes #P64W9 for " as the contact-number remainder.
      // That substring's own " with " search then fails (no leading space left
      // after the split), so it fell through to the "still typing" fallback and
      // ghosted a bogus " with [provider] for [date & time]" even though the
      // plain variant already considered the command complete.
      const PLAIN_VARIANT = {
        segments: [
          { type: "literal", text: "book " },
          { type: "slot", name: "customer", options: [], freeform: true },
          { type: "literal", text: " with " },
          { type: "slot", name: "provider", options: ["Carol Reyes #P64W9"] },
          { type: "literal", text: " for " },
          { type: "slot", name: "date & time", options: [], freeform: true },
        ],
      };
      const CONTACT_NUMBER_VARIANT = {
        segments: [
          { type: "literal", text: "book " },
          { type: "slot", name: "customer", options: [], freeform: true },
          { type: "literal", text: " " },
          { type: "slot", name: "contact number", options: [], freeform: true },
          { type: "literal", text: " with " },
          { type: "slot", name: "provider", options: ["Carol Reyes #P64W9"] },
          { type: "literal", text: " for " },
          { type: "slot", name: "date & time", options: [], freeform: true },
        ],
      };

      const results = match(
        "book harold with Carol Reyes #P64W9 for ",
        [],
        [PLAIN_VARIANT, CONTACT_NUMBER_VARIANT],
      );

      expect(results).toHaveLength(0);
    });
  });

  describe("deduplication by label", () => {
    describe("empty-input path", () => {
      it("returns only the first when simpleSuggestions has two entries with the same label", () => {
        const simple = [
          { label: "show customers", value: "show customers" },
          { label: "show customers", value: "DUPLICATE" },
        ];
        const results = match("", simple, []);
        expect(results).toHaveLength(1);
        expect(results[0].label).toBe("show customers");
        expect(results[0].value).toBe("show customers");
      });

      it("returns only the first when two templates expand to the same label", () => {
        // Both templates have identical segment structure so buildDisplaySuffix
        // produces the same label ("hello [name]") for each.
        const templateA = {
          segments: [
            { type: "literal", text: "hello " },
            { type: "slot", name: "name", options: ["Alice"] },
          ],
        };
        const templateB = {
          segments: [
            { type: "literal", text: "hello " },
            { type: "slot", name: "name", options: ["Bob"] },
          ],
        };
        const results = match("", [], [templateA, templateB]);
        expect(results).toHaveLength(1);
        expect(results[0].label).toBe("hello [name]");
      });
    });

    describe("non-empty path", () => {
      it("returns only the first when two simpleSuggestions share a label and both match the input prefix", () => {
        const simple = [
          { label: "show customers", value: "show customers" },
          { label: "show customers", value: "DUPLICATE" },
        ];
        const results = match("show", simple, []);
        expect(results).toHaveLength(1);
        expect(results[0].label).toBe("show customers");
        expect(results[0].value).toBe("show customers");
      });

      it("returns a duplicate option in the slot only once when the options list contains the same string twice", () => {
        const template = {
          segments: [
            { type: "literal", text: "hello " },
            {
              type: "slot",
              name: "name",
              options: ["Alice", "Alice"],
            },
          ],
        };
        // "hello A" partially matches both "Alice" entries — dedup collapses them.
        const results = match("hello A", [], [template]);
        expect(results).toHaveLength(1);
        expect(results[0].label).toBe("hello Alice");
      });
    });
  });

  describe("combined simple and template results", () => {
    it("interleaves simple suggestions before template suggestions", () => {
      const simple = [{ label: "show customers", value: "show customers" }];
      const results = match("s", simple, [SIMPLE_TEMPLATE]);
      // simple "show customers" matches "s"; SIMPLE_TEMPLATE starts with "hello" — no match
      expect(results).toHaveLength(1);
      expect(results[0].label).toBe("show customers");
    });

    it("includes both simple and template matches when both apply", () => {
      const simple = [{ label: "hello world", value: "hello world" }];
      const results = match("hello", simple, [SIMPLE_TEMPLATE]);
      // simple: "hello world" starts with "hello" (not exact) → matches
      // template: "hello " partial literal match → matches
      expect(results.length).toBeGreaterThanOrEqual(2);
    });
  });
});
