const test = require("node:test");
const assert = require("node:assert/strict");

const {
  bandFromConfig,
  centeredHysteresisUpdate,
  presetBandFromConfig,
  targetFromConfig,
  thresholdsForBand,
} = require("../web/hysteresis-target.js");

const config = {
  heat_on_below: 71,
  heat_off_at: 72,
  cool_on_above: 76,
  cool_off_at: 74,
};

test("heat target preserves the existing threshold width", () => {
  const update = centeredHysteresisUpdate(config, "heat", 70);

  assert.equal(update.heat_on_below, 69.5);
  assert.equal(update.heat_off_at, 70.5);
  assert.equal(update.enable_heat, true);
  assert.equal(update.enable_cool, false);
});

test("cool target preserves the existing threshold width", () => {
  const update = centeredHysteresisUpdate(config, "cool", 70);

  assert.equal(update.cool_on_above, 71);
  assert.equal(update.cool_off_at, 69);
  assert.equal(update.enable_heat, false);
  assert.equal(update.enable_cool, true);
});

test("an explicit comfort band overrides heat thresholds", () => {
  const update = centeredHysteresisUpdate(
    config,
    "heat",
    70,
    3
  );

  assert.equal(update.hysteresis_band, 3);
  assert.equal(update.heat_on_below, 67);
  assert.equal(update.heat_off_at, 73);
});

test("an explicit zero band uses the target for both cool thresholds", () => {
  const update = centeredHysteresisUpdate(
    config,
    "cool",
    70,
    0
  );

  assert.equal(update.hysteresis_band, 0);
  assert.equal(update.cool_on_above, 70);
  assert.equal(update.cool_off_at, 70);
});

test("display target is the center of existing thresholds", () => {
  assert.equal(targetFromConfig(config, "heat"), 72);
  assert.equal(targetFromConfig(config, "cool"), 75);
});

test("manual heat thresholds derive a custom comfort band", () => {
  const custom = { ...config, heat_on_below: 69, heat_off_at: 72 };

  assert.equal(bandFromConfig(custom, "heat"), 1.5);
  assert.equal(presetBandFromConfig(custom, "heat"), null);
});

test("manual thresholds matching a preset select that preset", () => {
  const preset = { ...config, heat_on_below: 69, heat_off_at: 71 };

  assert.equal(bandFromConfig(preset, "heat"), 1);
  assert.equal(presetBandFromConfig(preset, "heat"), 1);
});

test("moving the dial preserves a custom heat band", () => {
  const custom = {
    ...config,
    hysteresis_band: 2,
    heat_on_below: 69,
    heat_off_at: 72,
  };
  const update = centeredHysteresisUpdate(custom, "heat", 71);

  assert.equal(update.hysteresis_band, 2);
  assert.equal(update.heat_on_below, 69.5);
  assert.equal(update.heat_off_at, 72.5);
});

test("selecting a comfort band preserves the manual threshold midpoint", () => {
  const custom = { ...config, heat_on_below: 69, heat_off_at: 72 };
  const update = thresholdsForBand(custom, "heat", 2);

  assert.equal(update.hysteresis_band, 2);
  assert.equal(update.heat_on_below, 68.5);
  assert.equal(update.heat_off_at, 72.5);
});

test("display target stays within the dial range", () => {
  assert.equal(
    targetFromConfig({ ...config, heat_on_below: 89, heat_off_at: 90 }, "heat"),
    89
  );
});
