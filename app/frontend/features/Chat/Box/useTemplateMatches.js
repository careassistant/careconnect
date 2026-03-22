import { useMemo } from "react";

function buildDisplaySuffix(segments, fromIndex) {
  let result = "";
  for (let i = fromIndex; i < segments.length; i++) {
    if (segments[i].type === "literal") result += segments[i].text;
    else result += `[${segments[i].name}]`;
  }
  return result;
}

function matchTemplateAt(input, segments, segIdx, inputPos) {
  if (segIdx >= segments.length) {
    return inputPos >= input.length ? [] : null;
  }

  const seg = segments[segIdx];
  const remaining = input.slice(inputPos);

  if (seg.type === "literal") {
    const literal = seg.text.toLowerCase();

    if (remaining.length < literal.length) {
      if (literal.startsWith(remaining)) {
        const restOfLiteral = seg.text.slice(remaining.length);
        const suffix = buildDisplaySuffix(segments, segIdx + 1);
        return [{ ghost: restOfLiteral + suffix, insertExtra: restOfLiteral }];
      }
      return null;
    }

    if (!remaining.startsWith(literal)) return null;
    return matchTemplateAt(
      input,
      segments,
      segIdx + 1,
      inputPos + literal.length,
    );
  }

  if (seg.type === "slot") {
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

    const filtered = seg.options.filter(
      (opt) =>
        opt.toLowerCase().startsWith(remaining) &&
        opt.toLowerCase() !== remaining,
    );

    if (filtered.length === 0) {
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

export function useTemplateMatches(rawText, simpleSuggestions, templates) {
  return useMemo(() => {
    const input = rawText.toLowerCase();

    if (!input) {
      const templateLabels = templates.map((t) => ({
        label: buildDisplaySuffix(t.segments, 0),
        value: t.segments[0].text,
      }));
      return [...simpleSuggestions, ...templateLabels];
    }

    const results = [];

    const simpleMatches = simpleSuggestions.filter(
      (s) =>
        s.label.toLowerCase().startsWith(input) &&
        s.label.toLowerCase() !== input,
    );
    results.push(...simpleMatches);

    for (const template of templates) {
      const templateResults = matchTemplateAt(input, template.segments, 0, 0);
      if (templateResults && templateResults.length > 0) {
        results.push(
          ...templateResults.map((r) => ({
            label: rawText + r.ghost,
            value: rawText + r.insertExtra,
          })),
        );
      }
    }

    return results;
  }, [rawText, simpleSuggestions, templates]);
}
