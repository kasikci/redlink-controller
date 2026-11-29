const test = require("node:test");
const assert = require("node:assert/strict");

const {
  degreesForValue,
  statusLabel,
  valueForDegrees,
} = require("../web/thermostat-dial.js");

test("dial maps the supported temperature range to the visible arc", () => {
  assert.equal(degreesForValue(41), 135);
  assert.equal(degreesForValue(65), 270);
  assert.equal(degreesForValue(89), 405);
});

test("dial converts arc positions back to rounded temperatures", () => {
  assert.equal(valueForDegrees(135), 41);
  assert.equal(valueForDegrees(270), 65);
  assert.equal(valueForDegrees(405), 89);
});

test("dial only reports active heating or cooling for the selected system", () => {
  assert.equal(statusLabel("heat", "heat"), "HEATING");
  assert.equal(statusLabel("heat", null), "HEAT");
  assert.equal(statusLabel("heat", "cool"), "HEAT");
  assert.equal(statusLabel("cool", "cool"), "COOLING");
});
