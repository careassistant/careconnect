import { useMemo } from "react";

// Builds the human-readable display string for all segments from `fromIndex`
// onward. Literal segments contribute their text directly; slot segments
// contribute a bracketed placeholder like "[service]". Used to construct the
// "ghost" suffix that appears grayed-out after the cursor in the autocomplete
// dropdown.
function buildDisplaySuffix(segments, fromIndex) {
  let result = "";
  for (let i = fromIndex; i < segments.length; i++) {
    if (segments[i].type === "literal") result += segments[i].text;
    else result += `[${segments[i].name}]`;
  }
  return result;
}

// Recursively walks the template's segment list against the user's input,
// consuming one segment per call. Returns an array of match objects
// `{ ghost, insertExtra }` on success, or null when the input doesn't fit the
// template at all.
//
//   ghost       — the text appended to rawText for display only (the grayed
//                 completion preview shown in the dropdown label)
//   insertExtra — the text actually inserted when the user accepts the
//                 suggestion (may differ from ghost: ghost shows the full
//                 remaining template structure, insertExtra only advances
//                 through the next separator so the user keeps typing slots)
//
// Base case: all segments consumed. The match is valid only if input is also
// fully consumed; a leftover input means it went past the template boundary.
function matchTemplateAt(input, segments, segIdx, inputPos) {
  if (segIdx >= segments.length) {
    return input.slice(inputPos).trim() === "" ? [] : null;
  }

  const seg = segments[segIdx];
  // Everything the user has typed that we haven't matched yet.
  const remaining = input.slice(inputPos);

  if (seg.type === "literal") {
    const literal = seg.text.toLowerCase();

    // Case 1 — Partial literal match: the user hasn't finished typing this
    // literal yet but what they have typed is a valid prefix of it. Offer a
    // single suggestion that completes the literal and shows the rest of the
    // template as a ghost. insertExtra only fills in the rest of this literal
    // (not the full suffix) so the user continues into the next slot.
    if (remaining.length < literal.length) {
      if (literal.startsWith(remaining)) {
        const restOfLiteral = seg.text.slice(remaining.length);
        const suffix = buildDisplaySuffix(segments, segIdx + 1);
        return [{ ghost: restOfLiteral + suffix, insertExtra: restOfLiteral }];
      }
      // Input doesn't match this literal at all — dead end.
      return null;
    }

    // Case 2 — Full literal match: the user has typed at least as many
    // characters as the literal. Verify the input actually starts with it,
    // then recurse into the next segment.
    if (!remaining.startsWith(literal)) return null;
    return matchTemplateAt(
      input,
      segments,
      segIdx + 1,
      inputPos + literal.length,
    );
  }

  if (seg.type === "slot") {
    // Case 1 — Full slot option consumed: one of the slot's options exactly
    // prefixes the remaining input. Recurse past it to check whether the rest
    // of the input also fits subsequent segments. This handles the user having
    // already typed a complete slot value and continuing to type the next
    // literal separator (e.g. "book haircut " where " " is a literal).
    for (const opt of seg.options) {
      const optLower = opt.toLowerCase();
      if (remaining.startsWith(optLower)) {
        const result = matchTemplateAt(
          input,
          segments,
          segIdx + 1,
          inputPos + optLower.length,
        );
        if (result !== null) return result;
      }
    }

    // Case 1b — Free-text slot (no predefined options, or freeform flag set):
    // accept any text up to the next literal separator. When the separator has
    // been typed, recurse into the segment after it. When it hasn't, show
    // option suggestions if any match the current input (freeform with options),
    // otherwise ghost the separator so the user knows what to type next.
    if (seg.options.length === 0 || seg.freeform) {
      if (
        segIdx + 1 < segments.length &&
        segments[segIdx + 1].type === "literal"
      ) {
        const nextSeg = segments[segIdx + 1];
        const sep = nextSeg.text.toLowerCase();
        // Try each occurrence of the separator left-to-right, returning the
        // first position that leads to a successful recursive match. This
        // handles multi-word freeform values (e.g. "qen empaces") where the
        // separator character also appears within the value itself.
        const remainingLower = remaining.toLowerCase();
        let searchFrom = 1;
        let searchIdx;
        while ((searchIdx = remainingLower.indexOf(sep, searchFrom)) > 0) {
          const result = matchTemplateAt(
            input,
            segments,
            segIdx + 2,
            inputPos + searchIdx + sep.length,
          );
          if (result !== null) return result;
          searchFrom = searchIdx + 1;
        }
        // For freeform slots with options, prefer option suggestions over ghosting the separator
        if (seg.freeform && seg.options.length > 0) {
          const filtered = seg.options.filter(
            (opt) =>
              opt.toLowerCase().startsWith(remaining.toLowerCase()) &&
              opt.toLowerCase() !== remaining.toLowerCase(),
          );
          if (filtered.length > 0) {
            const suffix = buildDisplaySuffix(segments, segIdx + 1);
            return filtered.map((opt) => ({
              ghost: opt.slice(remaining.length) + suffix,
              insertExtra: opt.slice(remaining.length) + nextSeg.text,
            }));
          }
        }
        const suffix = buildDisplaySuffix(segments, segIdx + 2);
        return [
          {
            ghost: nextSeg.text + suffix,
            insertExtra: remaining.length > 0 ? nextSeg.text : "",
          },
        ];
      } else if (segIdx + 1 >= segments.length) {
        // Terminal freeform slot: whether or not the user has typed anything
        // into it yet, this is a fully valid match with nothing left to ghost.
        // Returning null here (as this used to) is indistinguishable from []
        // when this is the outermost call, but when this recursion is nested
        // inside an earlier freeform slot's separator search (e.g. a freeform
        // customer slot followed by " with [provider] for [date & time]"),
        // null tells that outer search "dead end, keep looking" — so it
        // exhausts its search and falls back to re-ghosting the whole
        // remaining template even though the user already typed all of it.
        return [];
      }
      return null;
    }

    // Partial slot matches: options that start with what the user has typed so
    // far but are not yet complete. These become individual suggestions.
    // Exclude exact matches here — they are handled below as a separate case.
    const filtered = seg.options.filter(
      (opt) =>
        opt.toLowerCase().startsWith(remaining) &&
        opt.toLowerCase() !== remaining,
    );

    if (filtered.length === 0) {
      // Case 2 — Exact slot match with no completions left: the user typed a
      // valid slot value in full but the input ends there. If the next segment
      // is a literal separator (e.g. a space or colon), ghost it in so the
      // user knows what to type next. insertExtra inserts that separator,
      // positioning the cursor ready for the following slot.
      const exact = seg.options.find((opt) => opt.toLowerCase() === remaining);
      if (exact && segIdx + 1 < segments.length) {
        const nextSeg = segments[segIdx + 1];
        if (nextSeg.type === "literal") {
          const suffix = buildDisplaySuffix(segments, segIdx + 2);
          return [{ ghost: nextSeg.text + suffix, insertExtra: nextSeg.text }];
        }
      }
      return null;
    }

    // Case 3 — Multiple partial slot matches: build one suggestion per
    // matching option. ghost shows the completion characters plus the full
    // remaining template structure so the user can see the whole pattern.
    // insertExtra only appends the completion characters plus the immediately
    // following literal separator (if any), stopping short of the next slot —
    // the user must fill subsequent slots themselves.
    const nextLiteral =
      segIdx + 1 < segments.length && segments[segIdx + 1].type === "literal"
        ? segments[segIdx + 1].text
        : "";
    const suffix = buildDisplaySuffix(segments, segIdx + 1);

    return filtered.map((opt) => ({
      ghost: opt.slice(remaining.length) + suffix,
      insertExtra: opt.slice(remaining.length) + nextLiteral,
    }));
  }

  return null;
}

// Primary hook. Returns a flat list of suggestion objects `{ label, value }`
// given the current raw text, a list of simple string suggestions, and a list
// of structured templates (each with a `segments` array).
//
//   label — the full string shown in the dropdown (rawText + ghost), giving
//           the user a preview of the completed command
//   value — the string inserted into the input on selection (rawText +
//           insertExtra), which may be shorter than label when the template
//           has more slots for the user to fill in afterward
export function useTemplateMatches(rawText, simpleSuggestions, templates) {
  return useMemo(() => {
    const input = rawText.toLowerCase();

    // Fast path — empty input: show all suggestions unfiltered. Templates are
    // rendered as their full display form (via buildDisplaySuffix from index 0)
    // so the dropdown acts as a command palette. value is set to the first
    // segment's text so accepting a template starts the user at the beginning
    // of the literal prefix rather than inserting the entire template at once.
    const dedup = (arr) => {
      const seen = new Set();
      return arr.filter((r) => {
        if (seen.has(r.label)) return false;
        seen.add(r.label);
        return true;
      });
    };

    if (!input) {
      const templateLabels = templates.map((t) => ({
        label: buildDisplaySuffix(t.segments, 0),
        value: t.segments[0].text,
        slots: buildDisplaySuffix(t.segments, 0).split(/(\[[^\]]+\])/),
      }));
      return dedup([...simpleSuggestions, ...templateLabels]);
    }

    const results = [];

    // Simple suggestions: plain prefix match. Exact matches are excluded
    // (nothing to complete) — only partial matches that still have something
    // to offer are shown.
    const simpleMatches = simpleSuggestions.filter(
      (s) =>
        s.label.toLowerCase().startsWith(input) &&
        s.label.toLowerCase() !== input,
    );
    results.push(...simpleMatches);

    // Template suggestions: run the recursive matcher against each template
    // starting at segment 0 and input position 0 up front, once, so we can
    // check for a fully-typed command before deciding what (if anything) to
    // ghost.
    const templateMatches = templates.map((template) => ({
      template,
      result: matchTemplateAt(input, template.segments, 0, 0),
    }));

    // If any template already matches the input completely (result is `[]`
    // — matched, nothing left to ghost), the command is done. Sibling
    // templates that merely share a literal prefix (e.g. book_appointment's
    // plain vs. optional-contact-number variants) can still produce a
    // spurious non-empty match by mis-splitting the same freeform text
    // differently — without this check that bogus ghost would be the only
    // suggestion in the list, since the correct template's "complete, done"
    // answer contributes nothing either way.
    const alreadyComplete = templateMatches.some(
      ({ result }) => result !== null && result.length === 0,
    );

    if (!alreadyComplete) {
      for (const { template, result } of templateMatches) {
        if (result && result.length > 0) {
          results.push(
            ...result.map((r) => ({
              label: rawText + r.ghost,
              value: rawText + r.insertExtra,
              slots: buildDisplaySuffix(template.segments, 0).split(
                /(\[[^\]]+\])/,
              ),
            })),
          );
        }
      }
    }

    return dedup(results);
  }, [rawText, simpleSuggestions, templates]);
}
