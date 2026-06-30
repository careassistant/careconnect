// Vector helpers mirroring the Ruby Assistant::CentroidClassifier /
// CategoryCentroids math so the browser classifier produces the same decisions
// as the server (within the e5-small embedding space it is calibrated against).

export function dot(a, b) {
  let sum = 0;
  for (let i = 0; i < a.length; i += 1) sum += a[i] * b[i];
  return sum;
}

export function magnitude(v) {
  return Math.sqrt(dot(v, v));
}

// Full cosine (not assuming pre-normalised inputs), matching
// CentroidClassifier#cosine_similarity.
export function cosine(a, b) {
  if (a.length !== b.length) {
    throw new Error(`Vector dimension mismatch: ${a.length} vs ${b.length}`);
  }
  const denom = magnitude(a) * magnitude(b);
  return denom === 0 ? 0 : dot(a, b) / denom;
}

// Softmax over a {key: score} map with a temperature, mirroring
// CentroidClassifier#softmax_probabilities (max-shifted for stability).
export function softmaxProbabilities(scores, temperature) {
  const keys = Object.keys(scores);
  const max = Math.max(...keys.map((k) => scores[k]));
  const exps = keys.map((k) => Math.exp((scores[k] - max) * temperature));
  const total = exps.reduce((acc, e) => acc + e, 0);
  const out = {};
  keys.forEach((k, i) => {
    out[k] = exps[i] / total;
  });
  return out;
}

// Mean of vectors then L2-normalise, mirroring CategoryCentroids#mean_centroid /
// #normalize. Used to build the DiscourseContinuity background centroid.
export function meanNormalize(vectors) {
  const size = vectors.length;
  const dim = vectors[0].length;
  const means = new Array(dim).fill(0);
  vectors.forEach((vec) => {
    for (let i = 0; i < dim; i += 1) means[i] += vec[i];
  });
  for (let i = 0; i < dim; i += 1) means[i] /= size;

  const mag = magnitude(means);
  if (mag === 0) return means;
  return means.map((v) => v / mag);
}
