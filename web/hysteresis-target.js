(function exposeHysteresisTarget(root, factory) {
  const api = factory();
  if (typeof module !== "undefined" && module.exports) {
    module.exports = api;
  }
  root.CenteredHysteresis = api;
})(typeof globalThis !== "undefined" ? globalThis : this, function buildApi() {
  function normalizeBand(value) {
    const band = Math.round(Number(value));
    if (!Number.isFinite(band)) {
      return 1;
    }
    return Math.min(3, Math.max(0, band));
  }

  function clampTarget(value, band = 1) {
    const target = Math.round(Number(value));
    if (!Number.isFinite(target)) {
      throw new Error("Target temperature is required");
    }
    return Math.min(90 - band, Math.max(40 + band, target));
  }

  function targetFromConfig(config, mode) {
    const first = Number(
      mode === "cool" ? config.cool_on_above : config.heat_on_below
    );
    const second = Number(
      mode === "cool" ? config.cool_off_at : config.heat_off_at
    );
    if (!Number.isFinite(first) || !Number.isFinite(second)) {
      return 70;
    }
    return clampTarget(
      (first + second) / 2,
      normalizeBand(config.hysteresis_band)
    );
  }

  function centeredHysteresisUpdate(config, mode, value) {
    const band = normalizeBand(config.hysteresis_band);
    const target = clampTarget(value, band);
    const update = {
      control_mode: "hysteresis",
      hysteresis_enabled: true,
      hysteresis_band: band,
      enable_heat: mode === "heat",
      enable_cool: mode === "cool",
      heat_on_below: Number(config.heat_on_below),
      heat_off_at: Number(config.heat_off_at),
      cool_on_above: Number(config.cool_on_above),
      cool_off_at: Number(config.cool_off_at),
    };

    if (mode === "cool") {
      update.cool_on_above = target + band;
      update.cool_off_at = target - band;
    } else {
      update.heat_on_below = target - band;
      update.heat_off_at = target + band;
    }
    return update;
  }

  return { centeredHysteresisUpdate, targetFromConfig };
});
