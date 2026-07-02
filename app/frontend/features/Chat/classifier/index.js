// Drives one turn's in-browser prediction: embed the current message once,
// reuse it for category (centroid classifier) and topic-shift (discourse), and
// return the wire payload the Orchestrator trusts — or null when there is
// nothing confident to send, in which case the caller sends no prediction and
// the server classifies as before.

import { classifyCategory } from "./centroidClassifier";
import { detectTopicShift } from "./discourseContinuity";
import { embed, isReady, warmUp } from "./embedder";
import { loadModel } from "./model";

export { warmUp, isReady };

export async function classifyTurn({ message, previousUserMessage }) {
  // Never block the send on a cold model — if it isn't warm yet, kick off the
  // download and skip the prediction this turn (graceful server fallback).
  if (!isReady()) {
    warmUp();
    return null;
  }

  const text = (message || "").trim();
  if (!text) return null;

  const model = await loadModel();
  if (!model) return null;

  const currEmbedding = await embed(text);
  if (!currEmbedding) return null; // warm-up failed → server fallback

  const category = classifyCategory(currEmbedding, model);

  const topicShift = await computeTopicShift(
    currEmbedding,
    previousUserMessage,
    model,
  );

  if (!category && topicShift === undefined) return null;

  const payload = { version: model.version };
  if (category) {
    payload.category = category.category;
    payload.topProb = category.topProb;
    payload.margin = category.margin;
  }
  if (topicShift !== undefined) payload.topicShift = topicShift;

  return payload;
}

// Returns true/false when both turns are present, or undefined when there is no
// prior user turn to compare against (the server then runs its own pass).
async function computeTopicShift(currEmbedding, previousUserMessage, model) {
  const prev = (previousUserMessage || "").trim();
  if (!prev) return undefined;

  const prevEmbedding = await embed(prev);
  return detectTopicShift(currEmbedding, prevEmbedding, model);
}
