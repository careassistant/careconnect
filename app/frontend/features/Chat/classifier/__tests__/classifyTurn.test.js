// Mock the model loader and the embedder so the real transformers.js model is
// never loaded; the category/discourse math under test stays real. The embedder
// uses an explicit factory so its `@huggingface/transformers` import is never
// resolved (the package need not be installed to run these tests).
jest.mock("../model");
jest.mock("../embedder", () => ({
  embed: jest.fn(),
  isReady: jest.fn(),
  warmUp: jest.fn(),
}));

import { classifyTurn } from "../index";
import { loadModel } from "../model";
import { embed, isReady, warmUp } from "../embedder";

const MODEL = {
  version: "v1",
  intentCategories: ["customer_ops", "session_ops", "analytics"],
  centroids: {
    customer_ops: [1, 0, 0],
    session_ops: [0, 1, 0],
    analytics: [0, 0, 1],
    continuation: [1, 0, 0],
    new_request: [0, 1, 0],
  },
  exampleEmbeddings: {
    customer_ops: [[1, 0, 0]],
    session_ops: [[0, 1, 0]],
    analytics: [[0, 0, 1]],
  },
  thresholds: {
    temperature: 20,
    probabilityThreshold: 0.38,
    probabilityMargin: 0.15,
    multiMinProbability: 0.2,
    multiMaxMargin: 0.1,
    nearestExampleThreshold: 0.55,
    nearestExampleMargin: 0.05,
    cueMarginHigh: 0.02,
    cueMarginLow: -0.02,
    topicMargin: 0.05,
  },
};

const VECTORS = {
  "queue Carl": [0, 1, 0], // → session_ops
  "find Bob": [1, 0, 0],
};

beforeEach(() => {
  jest.clearAllMocks();
  loadModel.mockResolvedValue(MODEL);
  embed.mockImplementation((text) =>
    Promise.resolve(VECTORS[text] || [0, 0, 1]),
  );
  isReady.mockReturnValue(true);
});

describe("classifyTurn", () => {
  it("returns null and warms the model when it is not ready", async () => {
    isReady.mockReturnValue(false);

    const result = await classifyTurn({ message: "queue Carl" });

    expect(result).toBeNull();
    expect(warmUp).toHaveBeenCalled();
    expect(embed).not.toHaveBeenCalled();
  });

  it("returns a confident category payload without a topic-shift when there is no prior turn", async () => {
    const result = await classifyTurn({ message: "queue Carl" });

    expect(result.version).toBe("v1");
    expect(result.category).toBe("session_ops");
    expect(result).not.toHaveProperty("topicShift");
  });

  it("includes a topic-shift signal when a prior user message is supplied", async () => {
    const result = await classifyTurn({
      message: "queue Carl",
      previousUserMessage: "find Bob",
    });

    expect(result.category).toBe("session_ops");
    expect(result.topicShift).toBe(true); // session_ops after a lookup → shift
  });

  it("returns null for an empty message", async () => {
    expect(await classifyTurn({ message: "   " })).toBeNull();
  });

  it("returns null when the model asset is unavailable", async () => {
    loadModel.mockResolvedValue(null);

    expect(await classifyTurn({ message: "queue Carl" })).toBeNull();
  });
});
