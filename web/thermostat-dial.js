(function exposeThermostatDial(root, factory) {
  const api = factory();
  if (typeof module !== "undefined" && module.exports) {
    module.exports = api;
  }
  root.ThermostatDial = api;
})(typeof globalThis !== "undefined" ? globalThis : this, function buildDial() {
  const minimum = 41;
  const maximum = 89;
  const startDegrees = 135;
  const sweepDegrees = 270;

  function clamp(value, lower, upper) {
    return Math.min(upper, Math.max(lower, value));
  }

  function degreesForValue(value) {
    const normalized = (clamp(Number(value), minimum, maximum) - minimum)
      / (maximum - minimum);
    return startDegrees + (normalized * sweepDegrees);
  }

  function valueForDegrees(degrees) {
    const clamped = clamp(Number(degrees), startDegrees, startDegrees + sweepDegrees);
    const fraction = (clamped - startDegrees) / sweepDegrees;
    return Math.round(minimum + (fraction * (maximum - minimum)));
  }

  function valueAtPoint(x, y, width, height) {
    const centerX = width / 2;
    const centerY = height / 2;
    let degrees = Math.atan2(y - centerY, x - centerX) * 180 / Math.PI;
    if (degrees < 0) {
      degrees += 360;
    }
    if (degrees < startDegrees) {
      if (degrees > 45) {
        degrees = degrees >= 90 ? startDegrees : startDegrees + sweepDegrees;
      } else {
        degrees += 360;
      }
    }
    return valueForDegrees(degrees);
  }

  function statusLabel(selectedMode, operatingMode) {
    if (selectedMode === "heat" && operatingMode === "heat") {
      return "HEATING";
    }
    if (selectedMode === "cool" && operatingMode === "cool") {
      return "COOLING";
    }
    return selectedMode === "cool" ? "COOL" : "HEAT";
  }

  return {
    degreesForValue,
    maximum,
    minimum,
    statusLabel,
    valueAtPoint,
    valueForDegrees,
  };
});
