const configForm = document.getElementById("config-form");
const errorBanner = document.getElementById("error-banner");
const connectionBadge = document.getElementById("connection-badge");
const modeHysteresisButton = document.getElementById("mode-hysteresis");
const modeManualButton = document.getElementById("mode-manual");
const modeScheduleButton = document.getElementById("mode-schedule");
const systemHeatButton = document.getElementById("system-heat");
const systemCoolButton = document.getElementById("system-cool");
const thermostatDial = document.getElementById("thermostat-dial");
const bandInput = document.getElementById("hysteresis-band");
const bandModeHeatButton = document.getElementById("band-mode-heat");
const bandModeCoolButton = document.getElementById("band-mode-cool");
const workingIndicator = document.getElementById("working-indicator");

let currentControlMode = "hysteresis";
let pendingControlMode = "hysteresis";
let currentConfig = {};
let latestSnapshot = null;
let selectedSystem = "heat";
let settingsBandMode = "heat";
let pendingLegacyBand = 1;
let desiredTarget = 70;
let isDraggingDial = false;
let isWorking = false;

async function apiGet(path) {
  const response = await fetch(path);
  if (!response.ok) {
    throw new Error(await response.text());
  }
  return response.json();
}

async function apiPost(path, payload) {
  const response = await fetch(path, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(payload),
  });
  if (!response.ok) {
    throw new Error(await response.text());
  }
  return response.json();
}

function updateError(message) {
  if (!message) {
    errorBanner.hidden = true;
    errorBanner.textContent = "";
    return;
  }
  errorBanner.hidden = false;
  errorBanner.textContent = message;
}

function numberValue(id) {
  const value = document.getElementById(id).value;
  return value === "" ? undefined : Number(value);
}

function requireNumber(id, label) {
  const value = numberValue(id);
  if (value === undefined || Number.isNaN(value)) {
    throw new Error(`${label} is required`);
  }
  return value;
}

function stringValue(id) {
  return document.getElementById(id).value.trim();
}

function titleForControlMode(mode) {
  if (mode === "manual") return "Manual";
  if (mode === "schedule") return "Schedule";
  return "Hysteresis";
}

function renderSnapshot(snapshot) {
  if (!snapshot) return;
  latestSnapshot = snapshot;

  const status = snapshot.status || {};
  const controller = snapshot.controller || {};
  const hasError = Boolean(snapshot.error);

  document.getElementById("temperature").textContent = status.temperature == null
    ? "--"
    : `${Math.round(Number(status.temperature))}°`;
  document.getElementById("service-status").textContent = hasError ? "Attention" : "Online";
  connectionBadge.classList.toggle("attention", hasError);
  updateError(snapshot.error || "");
  renderDial(controller.mode || null);
  fillManualDefaults(status, snapshot.config || currentConfig);
}

function fillConfig(config) {
  if (!config) return;
  currentConfig = { ...config };
  currentControlMode = config.control_mode || "hysteresis";
  pendingControlMode = currentControlMode;
  applyControlModeUi(pendingControlMode);

  selectedSystem = config.enable_cool && !config.enable_heat ? "cool" : "heat";
  desiredTarget = CenteredHysteresis.targetFromConfig(currentConfig, selectedSystem);
  applySystemUi(selectedSystem, false);

  document.getElementById("config-enable-heat").checked = Boolean(config.enable_heat);
  document.getElementById("config-enable-cool").checked = Boolean(config.enable_cool);
  document.getElementById("heat-on-below").value = config.heat_on_below ?? "";
  document.getElementById("heat-off-at").value = config.heat_off_at ?? "";
  document.getElementById("cool-on-above").value = config.cool_on_above ?? "";
  document.getElementById("cool-off-at").value = config.cool_off_at ?? "";
  document.getElementById("poll-interval").value = config.poll_interval_seconds ?? "";
  pendingLegacyBand = Math.min(
    3,
    Math.max(0, Math.round(Number(config.hysteresis_band ?? 1)))
  );
  settingsBandMode = selectedSystem;
  applyBandModeUi(settingsBandMode);
  document.getElementById("control-mode-label").textContent = titleForControlMode(currentControlMode);
  renderDial(latestSnapshot?.controller?.mode || null);
}

function fillManualDefaults(status, config) {
  const dialog = document.getElementById("manual-dialog");
  if (dialog.open) return;

  document.getElementById("manual-heat-setpoint").value = status.heat_setpoint ?? 70;
  document.getElementById("manual-cool-setpoint").value = status.cool_setpoint ?? 76;
  document.getElementById("manual-heat-hold").value = config.hold_minutes ?? 60;
  document.getElementById("manual-cool-hold").value = config.hold_minutes ?? 60;
  document.getElementById("manual-fan-mode").value = status.fan_mode === 1 ? "on" : "auto";
}

function applySystemUi(mode, updateTarget = true) {
  selectedSystem = mode === "cool" ? "cool" : "heat";
  systemHeatButton.classList.toggle("active", selectedSystem === "heat");
  systemHeatButton.setAttribute("aria-pressed", String(selectedSystem === "heat"));
  systemCoolButton.classList.toggle("active", selectedSystem === "cool");
  systemCoolButton.setAttribute("aria-pressed", String(selectedSystem === "cool"));

  if (updateTarget) {
    desiredTarget = CenteredHysteresis.targetFromConfig(currentConfig, selectedSystem);
  }
  renderDial(latestSnapshot?.controller?.mode || null);
}

function applyControlModeUi(mode) {
  const view = ControlMode.controlModeView(mode);
  modeHysteresisButton.classList.toggle("active", view.hysteresisActive);
  modeHysteresisButton.setAttribute("aria-pressed", String(view.hysteresisActive));
  modeManualButton.classList.toggle("active", view.manualActive);
  modeManualButton.setAttribute("aria-pressed", String(view.manualActive));
  modeScheduleButton.classList.toggle("active", view.scheduleActive);
  modeScheduleButton.setAttribute("aria-pressed", String(view.scheduleActive));
  document.getElementById("schedule-note").textContent = view.note;
  document.getElementById("band-section").hidden = !view.hysteresisActive;
}

function applyBandModeUi(mode) {
  settingsBandMode = mode === "cool" ? "cool" : "heat";
  bandModeHeatButton.classList.toggle("active", settingsBandMode === "heat");
  bandModeHeatButton.setAttribute("aria-pressed", String(settingsBandMode === "heat"));
  bandModeCoolButton.classList.toggle("active", settingsBandMode === "cool");
  bandModeCoolButton.setAttribute("aria-pressed", String(settingsBandMode === "cool"));
  bandInput.style.setProperty(
    "--mode-color",
    settingsBandMode === "cool" ? "var(--cool)" : "var(--heat)"
  );
  syncBandFromThresholds();
}

function initializeDialTicks() {
  const ticks = document.getElementById("dial-ticks");
  for (let index = 0; index <= 50; index += 1) {
    const tick = document.createElement("span");
    tick.className = `dial-tick${index % 5 === 0 ? " major" : ""}`;
    tick.style.setProperty("--tick-angle", `${225 + (270 * index / 50)}deg`);
    tick.dataset.progress = String(index / 50);
    ticks.appendChild(tick);
  }
}

function renderDial(operatingMode) {
  const roundedTarget = Math.round(desiredTarget);
  const progress = (roundedTarget - ThermostatDial.minimum)
    / (ThermostatDial.maximum - ThermostatDial.minimum);

  thermostatDial.classList.toggle("heat", selectedSystem === "heat");
  thermostatDial.classList.toggle("cool", selectedSystem === "cool");
  thermostatDial.setAttribute("aria-label", `${selectedSystem === "heat" ? "Heat" : "Cool"} temperature`);
  thermostatDial.setAttribute("aria-valuenow", String(roundedTarget));
  document.getElementById("dial-target").textContent = `${roundedTarget}°`;
  document.getElementById("dial-status").textContent = ThermostatDial.statusLabel(
    selectedSystem,
    operatingMode
  );
  document.getElementById("dial-marker").style.setProperty(
    "--marker-angle",
    `${ThermostatDial.degreesForValue(roundedTarget) + 90}deg`
  );
  document.querySelectorAll(".dial-tick").forEach((tick) => {
    tick.classList.toggle("active", Number(tick.dataset.progress) <= progress);
  });

}

function settingsDraft() {
  return {
    ...currentConfig,
    heat_on_below: numberValue("heat-on-below"),
    heat_off_at: numberValue("heat-off-at"),
    cool_on_above: numberValue("cool-on-above"),
    cool_off_at: numberValue("cool-off-at"),
  };
}

function formatTemperature(value) {
  if (!Number.isFinite(value)) return "--";
  if (Number.isInteger(value)) return String(value);
  return String(Number(value.toFixed(2)));
}

function syncBandFromThresholds() {
  const draft = settingsDraft();
  const band = CenteredHysteresis.bandFromConfig(draft, settingsBandMode);
  const preset = CenteredHysteresis.presetBandFromConfig(draft, settingsBandMode);
  bandInput.value = String(Math.min(3, Math.max(0, band)));
  bandInput.dataset.actualBand = String(band);
  document.getElementById("hysteresis-band-value").textContent = preset == null
    ? `Custom · ±${formatTemperature(band)}°F`
    : `±${formatTemperature(band)}°F`;

  const start = Number(
    settingsBandMode === "cool" ? draft.cool_on_above : draft.heat_on_below
  );
  const stop = Number(
    settingsBandMode === "cool" ? draft.cool_off_at : draft.heat_off_at
  );
  const summary = document.getElementById("hysteresis-summary");
  summary.replaceChildren();
  const startLabel = document.createElement("span");
  startLabel.textContent = `Starts ${formatTemperature(start)}°`;
  const stopLabel = document.createElement("span");
  stopLabel.textContent = `Stops ${formatTemperature(stop)}°`;
  summary.append(startLabel, stopLabel);
}

function applyBandPresetToSettings() {
  const update = CenteredHysteresis.thresholdsForBand(
    settingsDraft(),
    settingsBandMode,
    Number(bandInput.value)
  );
  pendingLegacyBand = update.hysteresis_band;
  if (settingsBandMode === "cool") {
    document.getElementById("cool-on-above").value = update.cool_on_above;
    document.getElementById("cool-off-at").value = update.cool_off_at;
  } else {
    document.getElementById("heat-on-below").value = update.heat_on_below;
    document.getElementById("heat-off-at").value = update.heat_off_at;
  }
  syncBandFromThresholds();
}

function setWorking(working) {
  isWorking = working;
  workingIndicator.hidden = !working;
  thermostatDial.setAttribute("aria-disabled", String(working));
  bandInput.disabled = working;
}

async function applyHysteresisTarget() {
  if (isWorking) return;
  setWorking(true);
  updateError("");
  try {
    const update = CenteredHysteresis.centeredHysteresisUpdate(
      currentConfig,
      selectedSystem,
      desiredTarget
    );
    const updated = await apiPost("/api/config", update);
    fillConfig(updated);
    await refreshStatus();
  } catch (error) {
    updateError(error.message || "Failed to apply temperature");
    await refreshConfig();
  } finally {
    setWorking(false);
  }
}

function updateDialFromPointer(event) {
  const rect = thermostatDial.getBoundingClientRect();
  desiredTarget = ThermostatDial.valueAtPoint(
    event.clientX - rect.left,
    event.clientY - rect.top,
    rect.width,
    rect.height
  );
  renderDial(latestSnapshot?.controller?.mode || null);
}

async function refreshStatus() {
  try {
    renderSnapshot(await apiGet("/api/status"));
  } catch (error) {
    connectionBadge.classList.add("attention");
    document.getElementById("service-status").textContent = "Attention";
    updateError(error.message || "Failed to load status");
  }
}

async function refreshConfig() {
  try {
    fillConfig(await apiGet("/api/config"));
  } catch (error) {
    updateError(error.message || "Failed to load configuration");
  }
}

async function refreshAll() {
  await Promise.all([refreshConfig(), refreshStatus()]);
}

async function sendCommand(action, payload = {}) {
  if (isWorking) return;
  setWorking(true);
  updateError("");
  try {
    await apiPost("/api/command", { action, ...payload });
    await refreshAll();
  } catch (error) {
    updateError(error.message || "Command failed");
  } finally {
    setWorking(false);
  }
}

function collectSettings() {
  const heatOnBelow = requireNumber("heat-on-below", "Heat on threshold");
  const heatOffAt = requireNumber("heat-off-at", "Heat off threshold");
  const coolOnAbove = requireNumber("cool-on-above", "Cool on threshold");
  const coolOffAt = requireNumber("cool-off-at", "Cool off threshold");
  if (heatOnBelow > heatOffAt) {
    throw new Error("Heat on threshold must not exceed the heat off threshold");
  }
  if (coolOnAbove < coolOffAt) {
    throw new Error("Cool on threshold must not be below the cool off threshold");
  }
  return {
    control_mode: pendingControlMode,
    enable_heat: document.getElementById("config-enable-heat").checked,
    enable_cool: document.getElementById("config-enable-cool").checked,
    hysteresis_band: pendingLegacyBand,
    heat_on_below: heatOnBelow,
    heat_off_at: heatOffAt,
    cool_on_above: coolOnAbove,
    cool_off_at: coolOffAt,
    poll_interval_seconds: requireNumber("poll-interval", "Poll interval"),
  };
}

function bindDialogs() {
  const menuDialog = document.getElementById("controller-menu");
  document.getElementById("menu-button").addEventListener("click", () => {
    menuDialog.showModal();
  });

  document.querySelectorAll("[data-close-dialog]").forEach((button) => {
    button.addEventListener("click", () => button.closest("dialog").close());
  });

  document.querySelectorAll("[data-open-dialog]").forEach((button) => {
    button.addEventListener("click", () => {
      button.closest("dialog")?.close();
      document.getElementById(button.dataset.openDialog).showModal();
    });
  });

  document.querySelectorAll("dialog").forEach((dialog) => {
    dialog.addEventListener("click", (event) => {
      if (event.target === dialog) dialog.close();
    });
  });

  document.getElementById("refresh-button").addEventListener("click", async () => {
    menuDialog.close();
    await refreshAll();
  });
}

function bindEvents() {
  configForm.addEventListener("submit", async (event) => {
    event.preventDefault();
    setWorking(true);
    updateError("");
    try {
      const updated = await apiPost("/api/config", collectSettings());
      fillConfig(updated);
      document.getElementById("settings-dialog").close();
      await refreshStatus();
    } catch (error) {
      updateError(error.message || "Failed to save settings");
    } finally {
      setWorking(false);
    }
  });

  [
    [modeHysteresisButton, "hysteresis"],
    [modeManualButton, "manual"],
    [modeScheduleButton, "schedule"],
  ].forEach(([button, mode]) => {
    button.addEventListener("click", () => {
      pendingControlMode = mode;
      applyControlModeUi(mode);
    });
  });

  systemHeatButton.addEventListener("click", () => applySystemUi("heat"));
  systemCoolButton.addEventListener("click", () => applySystemUi("cool"));

  bandModeHeatButton.addEventListener("click", () => applyBandModeUi("heat"));
  bandModeCoolButton.addEventListener("click", () => applyBandModeUi("cool"));
  bandInput.addEventListener("input", applyBandPresetToSettings);
  ["heat-on-below", "heat-off-at", "cool-on-above", "cool-off-at"].forEach((id) => {
    document.getElementById(id).addEventListener("input", () => {
      const mode = id.startsWith("cool") ? "cool" : "heat";
      if (settingsBandMode === mode) syncBandFromThresholds();
    });
  });

  thermostatDial.addEventListener("pointerdown", (event) => {
    if (isWorking) return;
    isDraggingDial = true;
    thermostatDial.setPointerCapture(event.pointerId);
    updateDialFromPointer(event);
  });
  thermostatDial.addEventListener("pointermove", (event) => {
    if (isDraggingDial) updateDialFromPointer(event);
  });
  thermostatDial.addEventListener("pointerup", async (event) => {
    if (!isDraggingDial) return;
    updateDialFromPointer(event);
    isDraggingDial = false;
    thermostatDial.releasePointerCapture(event.pointerId);
    await applyHysteresisTarget();
  });
  thermostatDial.addEventListener("pointercancel", () => {
    isDraggingDial = false;
  });
  thermostatDial.addEventListener("keydown", async (event) => {
    if (isWorking || !["ArrowUp", "ArrowRight", "ArrowDown", "ArrowLeft"].includes(event.key)) {
      return;
    }
    event.preventDefault();
    const delta = ["ArrowUp", "ArrowRight"].includes(event.key) ? 1 : -1;
    desiredTarget = Math.min(
      ThermostatDial.maximum,
      Math.max(ThermostatDial.minimum, desiredTarget + delta)
    );
    renderDial(latestSnapshot?.controller?.mode || null);
    await applyHysteresisTarget();
  });

  document.getElementById("manual-heat").addEventListener("click", () => sendCommand("heat", {
    setpoint: requireNumber("manual-heat-setpoint", "Heat setpoint"),
    hold_minutes: numberValue("manual-heat-hold"),
  }));
  document.getElementById("manual-cool").addEventListener("click", () => sendCommand("cool", {
    setpoint: requireNumber("manual-cool-setpoint", "Cool setpoint"),
    hold_minutes: numberValue("manual-cool-hold"),
  }));
  document.getElementById("manual-fan").addEventListener("click", () => sendCommand("fan", {
    mode: stringValue("manual-fan-mode"),
  }));
  document.getElementById("manual-cancel").addEventListener("click", () => sendCommand("cancel"));

  bindDialogs();
}

initializeDialTicks();
bindEvents();
applySystemUi("heat", false);
refreshAll();
setInterval(refreshStatus, 10000);
