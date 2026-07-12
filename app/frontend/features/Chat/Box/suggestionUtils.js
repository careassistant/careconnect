import {
  $createLineBreakNode,
  $createParagraphNode,
  $createTextNode,
  $getRoot,
} from "lexical";

export const SIMPLE_SUGGESTIONS = [
  { label: "waiting customers", value: "waiting customers" },
  { label: "in-session customers", value: "in-session customers" },
  { label: "show customers", value: "show customers" },
  { label: "list available professionals", value: "list available professionals" },
];

export function selectSuggestion(editor, text) {
  editor.update(() => {
    $getRoot().clear();
    const paragraph = $createParagraphNode();
    const lines = text.split("\n");
    let lastTextNode;
    lines.forEach((line, i) => {
      if (i > 0) paragraph.append($createLineBreakNode());
      lastTextNode = $createTextNode(line);
      paragraph.append(lastTextNode);
    });
    $getRoot().append(paragraph);
    lastTextNode.selectEnd();
  });
  editor.focus();
}
