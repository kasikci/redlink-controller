const test = require("node:test");
const assert = require("node:assert/strict");

const {
  nearestSample,
  normalizedZoomRange,
} = require("../web/monitoring-chart.js");

test("nearestSample returns the closest timestamp at either edge and between samples", () => {
  const samples = [
    { recorded_at: 100, indoor_temperature: 68 },
    { recorded_at: 200, indoor_temperature: 69 },
    { recorded_at: 400, indoor_temperature: 70 },
  ];

  assert.equal(nearestSample(samples, 20), samples[0]);
  assert.equal(nearestSample(samples, 310), samples[2]);
  assert.equal(nearestSample(samples, 800), samples[2]);
});

test("normalizedZoomRange sorts endpoints and rejects accidental short drags", () => {
  assert.deepEqual(normalizedZoomRange(240, 120, 60), { start: 120, end: 240 });
  assert.equal(normalizedZoomRange(120, 150, 60), null);
  assert.equal(normalizedZoomRange(Number.NaN, 240, 60), null);
});
