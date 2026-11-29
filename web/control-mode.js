(function exposeControlMode(root, factory) {
  const api = factory();
  if (typeof module !== "undefined" && module.exports) {
    module.exports = api;
  }
  root.ControlMode = api;
})(typeof globalThis !== "undefined" ? globalThis : this, function buildControlMode() {
  function controlModeView(mode) {
    const normalized = ["manual", "schedule"].includes(mode)
      ? mode
      : "hysteresis";
    const notes = {
      manual: "Manual mode runs only manual commands and disables automatic hysteresis.",
      schedule: "Schedule mode follows the thermostat schedule and disables hysteresis settings.",
    };

    return {
      hysteresisActive: normalized === "hysteresis",
      manualActive: normalized === "manual",
      scheduleActive: normalized === "schedule",
      note: notes[normalized] || "",
    };
  }

  return { controlModeView };
});
