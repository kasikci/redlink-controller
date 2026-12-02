const SVG_NS = "http://www.w3.org/2000/svg";
const state = { hours: 24, data: null };

function formatTemperature(value) {
  return Number.isFinite(Number(value)) ? `${Math.round(Number(value))}°` : "--";
}

function formatDuration(seconds) {
  const totalMinutes = Math.max(0, Math.round(Number(seconds || 0) / 60));
  if (totalMinutes < 60) return `${totalMinutes}m`;
  const hours = Math.floor(totalMinutes / 60);
  const minutes = totalMinutes % 60;
  return minutes ? `${hours}h ${minutes}m` : `${hours}h`;
}

function formatDateTime(timestamp) {
  if (!Number.isFinite(Number(timestamp))) return "--";
  return new Intl.DateTimeFormat(undefined, {
    month: "short",
    day: "numeric",
    hour: "numeric",
    minute: "2-digit",
  }).format(new Date(Number(timestamp) * 1000));
}

function setText(id, value) {
  document.getElementById(id).textContent = value;
}

function updateAlert(message) {
  const alert = document.getElementById("monitor-alert");
  alert.hidden = !message;
  alert.textContent = message || "";
}

async function loadMonitoring() {
  setText("updated-label", "Refreshing…");
  try {
    const response = await fetch(`/api/monitoring?hours=${state.hours}`);
    if (!response.ok) throw new Error(await response.text());
    state.data = await response.json();
    renderDashboard(state.data);
  } catch (error) {
    updateAlert(error.message || "Unable to load monitoring data");
    setText("updated-label", "Update failed");
  }
}

function renderDashboard(data) {
  if (!data.enabled) {
    updateAlert(data.error || "Monitoring is disabled on this server.");
    setText("updated-label", "Monitoring disabled");
    return;
  }

  updateAlert(data.weather_error ? `Outdoor weather is temporarily stale: ${data.weather_error}` : "");
  setText("updated-label", `Updated ${formatDateTime(data.generated_at)}`);
  setText("outdoor-label", `Outdoor · ${data.location?.label || "configured location"}`);
  renderLive(data);
  renderSummary(data.summary || {});
  renderChart(data);
  renderCycles(data.cycles || [], data.generated_at);
}

function renderLive(data) {
  const latest = data.latest_sample || {};
  const outdoor = data.current_outdoor || {};
  setText("live-indoor", formatTemperature(latest.indoor_temperature));
  setText("live-outdoor", formatTemperature(outdoor.temperature_f ?? outdoor.outdoor_temperature));
  const station = outdoor.station || outdoor.outdoor_station;
  const observed = outdoor.observed_at || outdoor.outdoor_observed_at;
  setText(
    "weather-source",
    station ? `${station} · ${formatDateTime(observed)}` : "Waiting for weather"
  );

  const equipment = latest.equipment_mode;
  setText("live-equipment", equipment ? `${equipment === "heat" ? "Heating" : "Cooling"}` : "Idle");
  const useCool = Boolean(latest.enable_cool) && !Boolean(latest.enable_heat);
  const mode = useCool ? "cool" : "heat";
  const target = latest[`${mode}_target`];
  const band = latest[`${mode}_band`];
  setText("live-setting", `${formatTemperature(target)} · ±${formatNumber(band)}°`);
  const start = mode === "heat" ? latest.heat_on_below : latest.cool_on_above;
  const stop = mode === "heat" ? latest.heat_off_at : latest.cool_off_at;
  setText("live-thresholds", `Starts ${formatTemperature(start)} · Stops ${formatTemperature(stop)}`);
}

function renderSummary(summary) {
  setText("runtime-value", formatDuration(summary.runtime_seconds));
  setText(
    "runtime-breakdown",
    `Heat ${formatDuration(summary.heat_runtime_seconds)} · Cool ${formatDuration(summary.cool_runtime_seconds)}`
  );
  setText("cycles-value", String(summary.cycle_count ?? 0));
  setText(
    "cycles-breakdown",
    `Heat ${summary.heat_cycle_count ?? 0} · Cool ${summary.cool_cycle_count ?? 0}`
  );
  setText("average-value", formatDuration(summary.average_cycle_seconds));
  setText(
    "trigger-weather",
    summary.average_outdoor_at_trigger == null
      ? "Outdoor at trigger --"
      : `Outdoor at trigger ${formatTemperature(summary.average_outdoor_at_trigger)}`
  );
  setText("duty-value", `${formatNumber(summary.duty_cycle_percent, 1)}%`);
}

function renderChart(data) {
  const chart = document.getElementById("timeline-chart");
  chart.replaceChildren();
  const samples = data.samples || [];
  if (!samples.length) {
    const message = svgElement("text", {
      x: 480,
      y: 190,
      "text-anchor": "middle",
      class: "chart-axis-label",
    });
    message.textContent = "Monitoring data will appear after the next thermostat poll.";
    chart.appendChild(message);
    return;
  }

  const width = 960;
  const height = 390;
  const margin = { top: 18, right: 20, bottom: 38, left: 52 };
  const plotWidth = width - margin.left - margin.right;
  const plotHeight = height - margin.top - margin.bottom;
  const end = Number(data.generated_at);
  const start = end - (Number(data.hours) * 3600);
  const values = [];
  samples.forEach((sample) => {
    [
      sample.indoor_temperature,
      sample.outdoor_temperature,
      sample.enable_heat ? sample.heat_target : null,
      sample.enable_cool ? sample.cool_target : null,
    ].forEach((value) => {
      if (Number.isFinite(Number(value))) values.push(Number(value));
    });
  });
  const minimum = Math.floor(Math.min(...values) - 2);
  const maximum = Math.ceil(Math.max(...values) + 2);
  const yRange = Math.max(4, maximum - minimum);
  const x = (timestamp) => margin.left + ((timestamp - start) / (end - start)) * plotWidth;
  const y = (temperature) => margin.top + ((maximum - temperature) / yRange) * plotHeight;

  (data.cycles || []).forEach((cycle) => {
    const cycleStart = Math.max(start, Number(cycle.started_at));
    const cycleEnd = Math.min(end, Number(cycle.ended_at || end));
    if (cycleEnd <= cycleStart) return;
    chart.appendChild(svgElement("rect", {
      x: x(cycleStart),
      y: margin.top,
      width: Math.max(1, x(cycleEnd) - x(cycleStart)),
      height: plotHeight,
      class: cycle.mode === "cool" ? "chart-cycle-cool" : "chart-cycle-heat",
    }));
  });

  for (let index = 0; index <= 5; index += 1) {
    const temperature = minimum + (yRange * index / 5);
    const lineY = y(temperature);
    chart.appendChild(svgElement("line", {
      x1: margin.left,
      y1: lineY,
      x2: width - margin.right,
      y2: lineY,
      class: "chart-grid",
    }));
    const label = svgElement("text", {
      x: margin.left - 9,
      y: lineY + 4,
      "text-anchor": "end",
      class: "chart-axis-label",
    });
    label.textContent = `${Math.round(temperature)}°`;
    chart.appendChild(label);
  }

  for (let index = 0; index <= 4; index += 1) {
    const timestamp = start + ((end - start) * index / 4);
    const lineX = x(timestamp);
    const label = svgElement("text", {
      x: lineX,
      y: height - 10,
      "text-anchor": index === 0 ? "start" : index === 4 ? "end" : "middle",
      class: "chart-axis-label",
    });
    label.textContent = new Intl.DateTimeFormat(undefined, {
      weekday: data.hours > 24 ? "short" : undefined,
      hour: "numeric",
      minute: data.hours <= 24 ? "2-digit" : undefined,
    }).format(new Date(timestamp * 1000));
    chart.appendChild(label);
  }

  addSeries(chart, samples, "outdoor_temperature", "chart-line chart-outdoor", x, y);
  addSeries(
    chart,
    samples,
    "heat_target",
    "chart-line chart-heat",
    x,
    y,
    (sample) => Boolean(sample.enable_heat)
  );
  addSeries(
    chart,
    samples,
    "cool_target",
    "chart-line chart-cool",
    x,
    y,
    (sample) => Boolean(sample.enable_cool)
  );
  addSeries(chart, samples, "indoor_temperature", "chart-line chart-indoor", x, y);
  addLatestPoint(chart, samples, "indoor_temperature", "chart-latest-indoor", x, y);
  addLatestPoint(chart, samples, "outdoor_temperature", "chart-latest-outdoor", x, y);
}

function addSeries(chart, samples, key, className, x, y, include = () => true) {
  let path = "";
  let drawing = false;
  samples.forEach((sample) => {
    const value = Number(sample[key]);
    if (!Number.isFinite(value) || !include(sample)) {
      drawing = false;
      return;
    }
    path += `${drawing ? " L" : "M"}${x(Number(sample.recorded_at)).toFixed(1)} ${y(value).toFixed(1)}`;
    drawing = true;
  });
  if (path) chart.appendChild(svgElement("path", { d: path, class: className }));
}

function addLatestPoint(chart, samples, key, className, x, y) {
  const sample = [...samples].reverse().find((item) => Number.isFinite(Number(item[key])));
  if (!sample) return;
  const point = svgElement("circle", {
    cx: x(Number(sample.recorded_at)),
    cy: y(Number(sample[key])),
    r: 4,
    class: className,
  });
  const title = svgElement("title");
  title.textContent = `${formatTemperature(sample[key])} at ${formatDateTime(sample.recorded_at)}`;
  point.appendChild(title);
  chart.appendChild(point);
}

function renderCycles(cycles, now) {
  const body = document.getElementById("cycles-body");
  const empty = document.getElementById("cycles-empty");
  body.replaceChildren();
  empty.hidden = cycles.length > 0;
  setText("cycle-count-label", `${cycles.length} shown`);
  cycles.forEach((cycle) => {
    const row = document.createElement("tr");
    const duration = (cycle.ended_at || now) - cycle.started_at;
    const values = [
      formatDateTime(cycle.started_at),
      cycle.mode,
      `${formatDuration(duration)}${cycle.ended_at ? "" : " · running"}`,
      `${formatTemperature(cycle.start_indoor_temperature)} → ${formatTemperature(cycle.end_indoor_temperature)}`,
      `${formatTemperature(cycle.start_outdoor_temperature)} → ${formatTemperature(cycle.end_outdoor_temperature)}`,
      formatTemperature(cycle.target_temperature),
      `±${formatNumber(cycle.band_degrees)}°`,
      `${formatTemperature(cycle.on_threshold)} → ${formatTemperature(cycle.off_threshold)}`,
    ];
    values.forEach((value, index) => {
      const cell = document.createElement("td");
      if (index === 1) {
        const chip = document.createElement("span");
        chip.className = `mode-chip ${cycle.mode}`;
        chip.textContent = cycle.mode === "cool" ? "Cool" : "Heat";
        cell.appendChild(chip);
      } else {
        cell.textContent = value;
      }
      row.appendChild(cell);
    });
    body.appendChild(row);
  });
}

function formatNumber(value, digits = 1) {
  if (!Number.isFinite(Number(value))) return "--";
  const number = Number(value);
  return Number.isInteger(number) ? String(number) : number.toFixed(digits);
}

function svgElement(name, attributes = {}) {
  const element = document.createElementNS(SVG_NS, name);
  Object.entries(attributes).forEach(([key, value]) => element.setAttribute(key, value));
  return element;
}

document.querySelectorAll("[data-hours]").forEach((button) => {
  button.addEventListener("click", () => {
    state.hours = Number(button.dataset.hours);
    document.querySelectorAll("[data-hours]").forEach((candidate) => {
      candidate.classList.toggle("active", candidate === button);
    });
    loadMonitoring();
  });
});

loadMonitoring();
setInterval(loadMonitoring, 60_000);
