import { detectTopicShift } from "../discourseContinuity";

const MODEL = {
  intentCategories: ["customer_ops", "session_ops", "analytics"],
  centroids: {
    customer_ops: [1, 0, 0],
    session_ops: [0, 1, 0],
    analytics: [0, 0, 1],
    continuation: [1, 0, 0],
    new_request: [0, 1, 0],
  },
  thresholds: { cueMarginHigh: 0.02, cueMarginLow: -0.02, topicMargin: 0.05 },
};

describe("detectTopicShift", () => {
  it("returns false (continuation) when the cue margin clearly favours continuation", () => {
    // curr ≈ continuation centroid → cueMargin ≈ +1.
    expect(detectTopicShift([1, 0, 0], [0, 0, 1], MODEL)).toBe(false);
  });

  it("returns true (shift) when the cue margin clearly favours a new request", () => {
    // curr ≈ new_request centroid → cueMargin ≈ -1.
    expect(detectTopicShift([0, 1, 0], [0, 0, 1], MODEL)).toBe(true);
  });

  describe("ambiguous cue margin → topical overlap breaks the tie", () => {
    const ambiguousCurr = [1, 1, 0]; // equidistant to continuation/new_request → cueMargin 0

    it("returns false when the prior turn is topically close (high topic margin)", () => {
      expect(detectTopicShift(ambiguousCurr, ambiguousCurr, MODEL)).toBe(false);
    });

    it("returns true when the prior turn is topically distant (low topic margin)", () => {
      expect(detectTopicShift(ambiguousCurr, [0, 0, 1], MODEL)).toBe(true);
    });
  });
});
