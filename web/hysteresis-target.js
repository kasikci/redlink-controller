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
    const minimum = 40 + band;
    const maximum = 90 - band;
    if (minimum > maximum) {
      return 65;
    }
    return Math.min(maximum, Math.max(minimum, target));
  }

  function clampExactTarget(value, band = 1) {
    const target = Number(value);
    if (!Number.isFinite(target)) {
      throw new Error("Target temperature is required");
    }
    const minimum = 40 + band;
    const maximum = 90 - band;
    if (minimum > maximum) {
      return 65;
    }
    return Math.min(maximum, Math.max(minimum, target));
  }

  function bandFromConfig(config, mode) {
    const first = Number(
      mode === "cool" ? config.cool_on_above : config.heat_on_below
    );
    const second = Number(
      mode === "cool" ? config.cool_off_at : config.heat_off_at
    );
    if (!Number.isFinite(first) || !Number.isFinite(second)) {
      return normalizeBand(config.hysteresis_band);
    }
    return Math.max(0, (first - second) * (mode === "cool" ? 0.5 : -0.5));
  }

  function presetBandFromConfig(config, mode) {
    const band = bandFromConfig(config, mode);
    const rounded = Math.round(band);
    return rounded >= 0 && rounded <= 3 && Math.abs(band - rounded) < 0.0001
      ? rounded
      : null;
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
    return Math.min(
      89,
      Math.max(41, clampTarget((first + second) / 2, bandFromConfig(config, mode)))
    );
  }

  function buildUpdate(config, mode, target, band, legacyBand) {
    const update = {
      control_mode: "hysteresis",
      hysteresis_enabled: true,
      hysteresis_band: legacyBand,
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

  function centeredHysteresisUpdate(config, mode, value, bandOverride) {
    const hasOverride = bandOverride !== undefined && bandOverride !== null;
    const band = hasOverride
      ? normalizeBand(bandOverride)
      : bandFromConfig(config, mode);
    return buildUpdate(
      config,
      mode,
      clampTarget(value, band),
      band,
      hasOverride ? band : normalizeBand(config.hysteresis_band)
    );
  }

  function thresholdsForBand(config, mode, bandValue) {
    const band = normalizeBand(bandValue);
    const first = Number(
      mode === "cool" ? config.cool_on_above : config.heat_on_below
    );
    const second = Number(
      mode === "cool" ? config.cool_off_at : config.heat_off_at
    );
    const center = Number.isFinite(first) && Number.isFinite(second)
      ? (first + second) / 2
      : 70;
    return buildUpdate(
      config,
      mode,
      clampExactTarget(center, band),
      band,
      band
    );
  }

  return {
    bandFromConfig,
    centeredHysteresisUpdate,
    presetBandFromConfig,
    targetFromConfig,
    thresholdsForBand,
  };
});
