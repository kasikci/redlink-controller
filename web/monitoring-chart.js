(function exposeMonitoringChart(root, factory) {
  const api = factory();
  if (typeof module === "object" && module.exports) {
    module.exports = api;
  } else {
    root.MonitoringChart = api;
  }
})(typeof globalThis === "undefined" ? this : globalThis, () => {
  function nearestSample(samples, timestamp) {
    if (!samples.length || !Number.isFinite(Number(timestamp))) return null;

    const target = Number(timestamp);
    let low = 0;
    let high = samples.length - 1;

    if (target <= Number(samples[low].recorded_at)) return samples[low];
    if (target >= Number(samples[high].recorded_at)) return samples[high];

    while (low + 1 < high) {
      const middle = Math.floor((low + high) / 2);
      if (Number(samples[middle].recorded_at) < target) {
        low = middle;
      } else {
        high = middle;
      }
    }

    const beforeDistance = target - Number(samples[low].recorded_at);
    const afterDistance = Number(samples[high].recorded_at) - target;
    return beforeDistance < afterDistance ? samples[low] : samples[high];
  }

  function normalizedZoomRange(first, second, minimumSeconds = 60) {
    const start = Math.min(Number(first), Number(second));
    const end = Math.max(Number(first), Number(second));
    if (!Number.isFinite(start) || !Number.isFinite(end)) return null;
    if (end - start < Number(minimumSeconds)) return null;
    return { start, end };
  }

  return { nearestSample, normalizedZoomRange };
});
