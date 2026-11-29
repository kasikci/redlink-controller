const test = require("node:test");
const assert = require("node:assert/strict");

const { controlModeView } = require("../web/control-mode.js");

test("manual mode is selected independently from schedule", () => {
  const view = controlModeView("manual");

  assert.equal(view.hysteresisActive, false);
  assert.equal(view.manualActive, true);
  assert.equal(view.scheduleActive, false);
  assert.match(view.note, /manual commands/i);
});
