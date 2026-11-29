const test = require("node:test");
const assert = require("node:assert/strict");

const {
  centeredHysteresisUpdate,
  targetFromConfig,
} = require("../web/hysteresis-target.js");

const config = {
  heat_on_below: 71,
  heat_off_at: 72,
  cool_on_above: 76,
  cool_off_at: 74,
};

test("heat target is centered one degree on either side", () => {
  const update = centeredHysteresisUpdate(config, "heat", 70);

  assert.equal(update.heat_on_below, 69);
  assert.equal(update.heat_off_at, 71);
  assert.equal(update.enable_heat, true);
  assert.equal(update.enable_cool, false);
});

test("cool target mirrors the centered heat behavior", () => {
  const update = centeredHysteresisUpdate(config, "cool", 70);

  assert.equal(update.cool_on_above, 71);
  assert.equal(update.cool_off_at, 69);
  assert.equal(update.enable_heat, false);
  assert.equal(update.enable_cool, true);
});

test("configured band controls the distance from the target", () => {
  const update = centeredHysteresisUpdate(
    { ...config, hysteresis_band: 3 },
    "heat",
    70
  );

  assert.equal(update.hysteresis_band, 3);
  assert.equal(update.heat_on_below, 67);
  assert.equal(update.heat_off_at, 73);
});

test("zero band uses the target for both thresholds", () => {
  const update = centeredHysteresisUpdate(
    { ...config, hysteresis_band: 0 },
    "cool",
    70
  );

  assert.equal(update.hysteresis_band, 0);
  assert.equal(update.cool_on_above, 70);
  assert.equal(update.cool_off_at, 70);
});

test("display target is the center of existing thresholds", () => {
  assert.equal(targetFromConfig(config, "heat"), 72);
  assert.equal(targetFromConfig(config, "cool"), 75);
});

test("display target stays within the dial range", () => {
  assert.equal(
    targetFromConfig({ ...config, heat_on_below: 89, heat_off_at: 90 }, "heat"),
    89
  );
});
