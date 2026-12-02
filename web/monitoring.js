const SVG_NS = "http://www.w3.org/2000/svg";
const state = { hours: 24, data: null, chartZoom: null };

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
  hideChartTooltip();
  const samples = data.samples || [];
  const fullEnd = Number(data.generated_at);
  const fullStart = fullEnd - (Number(data.hours) * 3600);
  let start = fullStart;
  let end = fullEnd;

  if (state.chartZoom) {
    start = Math.max(fullStart, Number(state.chartZoom.start));
    end = Math.min(fullEnd, Number(state.chartZoom.end));
    if (end - start < 60) {
      state.chartZoom = null;
      start = fullStart;
      end = fullEnd;
    } else {
      state.chartZoom = { start, end };
    }
  }
  updateChartZoomControls(start, end);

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
  const visibleSamples = samples.filter((sample) => {
    const timestamp = Number(sample.recorded_at);
    return timestamp >= start && timestamp <= end;
  });
  const values = [];
  (visibleSamples.length ? visibleSamples : samples).forEach((sample) => {
    [
      sample.indoor_temperature,
      sample.outdoor_temperature,
      sample.enable_heat ? sample.heat_target : null,
      sample.enable_cool ? sample.cool_target : null,
    ].forEach((value) => {
      if (Number.isFinite(Number(value))) values.push(Number(value));
    });
  });
  const minimum = values.length ? Math.floor(Math.min(...values) - 2) : 60;
  const maximum = values.length ? Math.ceil(Math.max(...values) + 2) : 80;
  const yRange = Math.max(4, maximum - minimum);
  const x = (timestamp) => margin.left + ((timestamp - start) / (end - start)) * plotWidth;
  const y = (temperature) => margin.top + ((maximum - temperature) / yRange) * plotHeight;

  const definitions = svgElement("defs");
  const clipPath = svgElement("clipPath", { id: "timeline-plot-clip" });
  clipPath.appendChild(svgElement("rect", {
    x: margin.left,
    y: margin.top,
    width: plotWidth,
    height: plotHeight,
  }));
  definitions.appendChild(clipPath);
  chart.appendChild(definitions);
  const cycleLayer = svgElement("g", { "clip-path": "url(#timeline-plot-clip)" });
  chart.appendChild(cycleLayer);

  (data.cycles || []).forEach((cycle) => {
    const cycleStart = Math.max(start, Number(cycle.started_at));
    const cycleEnd = Math.min(end, Number(cycle.ended_at || end));
    if (cycleEnd <= cycleStart) return;
    const cycleX = x(cycleStart);
    const cycleWidth = Math.max(1, x(cycleEnd) - cycleX);
    cycleLayer.appendChild(svgElement("rect", {
      x: cycleX,
      y: margin.top,
      width: cycleWidth,
      height: plotHeight,
      class: cycle.mode === "cool" ? "chart-cycle-cool" : "chart-cycle-heat",
    }));
    cycleLayer.appendChild(svgElement("rect", {
      x: cycleX,
      y: margin.top,
      width: cycleWidth,
      height: 4,
      class: cycle.mode === "cool" ? "chart-cycle-cap-cool" : "chart-cycle-cap-heat",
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
      weekday: end - start > 86_400 ? "short" : undefined,
      hour: "numeric",
      minute: end - start <= 86_400 ? "2-digit" : undefined,
    }).format(new Date(timestamp * 1000));
    chart.appendChild(label);
  }

  const seriesLayer = svgElement("g", { "clip-path": "url(#timeline-plot-clip)" });
  chart.appendChild(seriesLayer);
  addSeries(seriesLayer, samples, "outdoor_temperature", "chart-line chart-outdoor", x, y);
  addSeries(
    seriesLayer,
    samples,
    "heat_target",
    "chart-line chart-heat",
    x,
    y,
    (sample) => Boolean(sample.enable_heat)
  );
  addSeries(
    seriesLayer,
    samples,
    "cool_target",
    "chart-line chart-cool",
    x,
    y,
    (sample) => Boolean(sample.enable_cool)
  );
  addSeries(seriesLayer, samples, "indoor_temperature", "chart-line chart-indoor", x, y);
  addLatestPoint(seriesLayer, visibleSamples, "indoor_temperature", "chart-latest-indoor", x, y);
  addLatestPoint(seriesLayer, visibleSamples, "outdoor_temperature", "chart-latest-outdoor", x, y);
  addChartInteraction(chart, samples, { width, margin, plotWidth, plotHeight, start, end, x });
}

function updateChartZoomControls(start, end) {
  const resetButton = document.getElementById("reset-chart-zoom");
  const label = document.getElementById("chart-window-label");
  resetButton.hidden = !state.chartZoom;
  label.textContent = state.chartZoom
    ? `${formatDateTime(start)} – ${formatDateTime(end)}`
    : "Drag across the chart to zoom";
}

function resetChartZoom() {
  if (!state.chartZoom) return;
  state.chartZoom = null;
  if (state.data) renderChart(state.data);
}

function hideChartTooltip() {
  document.getElementById("chart-tooltip").hidden = true;
}

function addChartInteraction(chart, samples, dimensions) {
  const { width, margin, plotWidth, plotHeight, start, end, x } = dimensions;
  const crosshair = svgElement("line", {
    y1: margin.top,
    y2: margin.top + plotHeight,
    class: "chart-crosshair",
    visibility: "hidden",
  });
  const selection = svgElement("rect", {
    y: margin.top,
    height: plotHeight,
    class: "chart-selection",
    visibility: "hidden",
  });
  const overlay = svgElement("rect", {
    x: margin.left,
    y: margin.top,
    width: plotWidth,
    height: plotHeight,
    class: "chart-interaction-layer",
  });
  chart.append(selection, crosshair, overlay);

  let dragStart = null;
  let tooltipPinned = false;
  const chartX = (event) => {
    const bounds = chart.getBoundingClientRect();
    const pointerX = ((event.clientX - bounds.left) / bounds.width) * width;
    return Math.max(margin.left, Math.min(margin.left + plotWidth, pointerX));
  };
  const timestampAt = (position) => start + ((position - margin.left) / plotWidth) * (end - start);
  const showNearest = (event, position) => {
    const sample = MonitoringChart.nearestSample(samples, timestampAt(position));
    if (!sample) return;
    showChartTooltip(event, sample);
    const sampleX = Math.max(margin.left, Math.min(margin.left + plotWidth, x(Number(sample.recorded_at))));
    crosshair.setAttribute("x1", sampleX);
    crosshair.setAttribute("x2", sampleX);
    crosshair.setAttribute("visibility", "visible");
  };

  overlay.addEventListener("pointerdown", (event) => {
    event.preventDefault();
    dragStart = chartX(event);
    tooltipPinned = false;
    selection.setAttribute("x", dragStart);
    selection.setAttribute("width", 0);
    selection.setAttribute("visibility", "visible");
    crosshair.setAttribute("visibility", "hidden");
    hideChartTooltip();
    overlay.setPointerCapture?.(event.pointerId);
  });

  overlay.addEventListener("pointermove", (event) => {
    const position = chartX(event);
    if (dragStart == null) {
      showNearest(event, position);
      return;
    }
    selection.setAttribute("x", Math.min(dragStart, position));
    selection.setAttribute("width", Math.abs(position - dragStart));
  });

  overlay.addEventListener("pointerup", (event) => {
    if (dragStart == null) return;
    const dragEnd = chartX(event);
    const dragDistance = Math.abs(dragEnd - dragStart);
    const firstTimestamp = timestampAt(dragStart);
    const secondTimestamp = timestampAt(dragEnd);
    dragStart = null;
    selection.setAttribute("visibility", "hidden");
    overlay.releasePointerCapture?.(event.pointerId);

    if (dragDistance >= 6) {
      const range = MonitoringChart.normalizedZoomRange(firstTimestamp, secondTimestamp, 60);
      if (range) {
        state.chartZoom = range;
        renderChart(state.data);
        return;
      }
    }
    tooltipPinned = event.pointerType !== "mouse";
    showNearest(event, dragEnd);
  });

  overlay.addEventListener("pointercancel", () => {
    dragStart = null;
    selection.setAttribute("visibility", "hidden");
    hideChartTooltip();
  });

  overlay.addEventListener("pointerleave", () => {
    if (dragStart != null || tooltipPinned) return;
    crosshair.setAttribute("visibility", "hidden");
    hideChartTooltip();
  });

  overlay.addEventListener("dblclick", (event) => {
    event.preventDefault();
    resetChartZoom();
  });
}

function showChartTooltip(event, sample) {
  const tooltip = document.getElementById("chart-tooltip");
  const useCool = sample.equipment_mode === "cool"
    || (!Boolean(sample.enable_heat) && Boolean(sample.enable_cool));
  const mode = useCool ? "cool" : "heat";
  const equipment = sample.equipment_mode === "heat"
    ? "Heating"
    : sample.equipment_mode === "cool" ? "Cooling" : "Idle";
  const controlMode = sample.control_mode
    ? `${sample.control_mode.charAt(0).toUpperCase()}${sample.control_mode.slice(1)}`
    : "--";
  const thresholdStart = mode === "heat" ? sample.heat_on_below : sample.cool_on_above;
  const thresholdStop = mode === "heat" ? sample.heat_off_at : sample.cool_off_at;

  const heading = document.createElement("strong");
  heading.textContent = formatDateTime(sample.recorded_at);
  tooltip.replaceChildren(heading);
  addTooltipRow(tooltip, "Indoor", formatTemperature(sample.indoor_temperature));
  addTooltipRow(tooltip, "Outdoor", formatTemperature(sample.outdoor_temperature));
  addTooltipRow(tooltip, "Equipment", equipment);
  addTooltipRow(tooltip, "Control", controlMode);
  addTooltipRow(
    tooltip,
    `${mode === "heat" ? "Heat" : "Cool"} setting`,
    `${formatTemperature(sample[`${mode}_target`])} · ±${formatNumber(sample[`${mode}_band`])}°`
  );
  addTooltipRow(
    tooltip,
    "Thresholds",
    `${mode === "heat" ? "On below" : "On above"} ${formatTemperature(thresholdStart)} · off ${formatTemperature(thresholdStop)}`
  );
  tooltip.hidden = false;

  const wrapper = tooltip.parentElement;
  const bounds = wrapper.getBoundingClientRect();
  const anchorX = event.clientX - bounds.left;
  const anchorY = event.clientY - bounds.top;
  let left = anchorX + 14;
  if (left + tooltip.offsetWidth > bounds.width - 8) {
    left = anchorX - tooltip.offsetWidth - 14;
  }
  left = Math.max(8, Math.min(left, bounds.width - tooltip.offsetWidth - 8));
  const top = Math.max(8, Math.min(
    anchorY - (tooltip.offsetHeight / 2),
    bounds.height - tooltip.offsetHeight - 8
  ));
  tooltip.style.left = `${left}px`;
  tooltip.style.top = `${top}px`;
}

function addTooltipRow(tooltip, label, value) {
  const row = document.createElement("div");
  row.className = "chart-tooltip-row";
  const labelElement = document.createElement("span");
  labelElement.textContent = label;
  const valueElement = document.createElement("span");
  valueElement.textContent = value;
  row.append(labelElement, valueElement);
  tooltip.appendChild(row);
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
    state.chartZoom = null;
    document.querySelectorAll("[data-hours]").forEach((candidate) => {
      candidate.classList.toggle("active", candidate === button);
    });
    loadMonitoring();
  });
});

document.getElementById("reset-chart-zoom").addEventListener("click", resetChartZoom);
document.getElementById("timeline-chart").addEventListener("keydown", (event) => {
  if (event.key === "Escape") resetChartZoom();
});

loadMonitoring();
setInterval(loadMonitoring, 60_000);
