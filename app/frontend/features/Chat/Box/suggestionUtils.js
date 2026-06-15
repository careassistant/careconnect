import {
  $createParagraphNode,
  $createTextNode,
  $getRoot,
} from "lexical";

export const SIMPLE_SUGGESTIONS = [
  { label: "list available professionals", value: "list available professionals" },
  { label: "show customers", value: "show customers" },
  { label: "waiting customers", value: "waiting customers" },
  { label: "in-session customers", value: "in-session customers" },
];

export function selectSuggestion(editor, text) {
  editor.update(() => {
    $getRoot().clear();
    const paragraph = $createParagraphNode();
    const textNode = $createTextNode(text);
    paragraph.append(textNode);
    $getRoot().append(paragraph);
    textNode.selectEnd();
  });
  editor.focus();
}
