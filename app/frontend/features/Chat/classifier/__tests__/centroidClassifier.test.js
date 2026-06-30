import { classifyCategory } from "../centroidClassifier";

const INTENT = ["customer_ops", "session_ops", "analytics"];

const CENTROIDS = {
  customer_ops: [1, 0, 0],
  session_ops: [0, 1, 0],
  analytics: [0, 0, 1],
};

const NORMAL_THRESHOLDS = {
  temperature: 20,
  probabilityThreshold: 0.38,
  probabilityMargin: 0.15,
  multiMinProbability: 0.2,
  multiMaxMargin: 0.1,
  nearestExampleThreshold: 0.55,
  nearestExampleMargin: 0.05,
};

function model(overrides = {}) {
  return {
    intentCategories: INTENT,
    centroids: CENTROIDS,
    exampleEmbeddings: {
      customer_ops: [[1, 0, 0]],
      session_ops: [[0, 1, 0]],
      analytics: [[0, 0, 1]],
    },
    thresholds: { ...NORMAL_THRESHOLDS, ...overrides },
  };
}

describe("classifyCategory — centroid pass", () => {
  it("returns the dominant category when one centroid clearly wins", () => {
    const result = classifyCategory([1, 0, 0], model());
    expect(result.category).toBe("customer_ops");
    expect(result.topProb).toBeGreaterThan(0.38);
  });

  it("returns null on a low-confidence tie (centroid :multi → defer to server)", () => {
    // Equidistant to customer_ops and session_ops, far from analytics.
    const result = classifyCategory([1, 1, 0], model());
    expect(result).toBeNull();
  });
});

describe("classifyCategory — nearest-example fallback", () => {
  // Force the centroid pass to abstain (never wins, never ties) so the
  // nearest-example pass is the one that decides.
  const abstainCentroid = {
    probabilityThreshold: 0.99,
    multiMinProbability: 0.99,
  };

  it("converts a centroid abstain into a win when an example is close enough", () => {
    const result = classifyCategory([1, 0, 0], model(abstainCentroid));
    expect(result.category).toBe("customer_ops");
  });

  it("returns null when neither pass is confident", () => {
    const result = classifyCategory(
      [1, 1, 1],
      model({ ...abstainCentroid, nearestExampleThreshold: 0.99 }),
    );
    expect(result).toBeNull();
  });
});
