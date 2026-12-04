import logging
import math
import sqlite3
import threading
import time
from dataclasses import asdict, dataclass
from datetime import datetime
from pathlib import Path
from typing import Any, Dict, Optional

import requests

from .config import AppConfig
from .models import ThermostatStatus

logger = logging.getLogger(__name__)


@dataclass(frozen=True)
class WeatherReading:
    temperature_f: float
    observed_at: float
    station: str


class NWSWeatherProvider:
    """Fetch the latest nearby station observation from the National Weather Service."""

    def __init__(
        self,
        latitude: float,
        longitude: float,
        session: Optional[requests.Session] = None,
        timeout_seconds: int = 5,
    ) -> None:
        self._latitude = latitude
        self._longitude = longitude
        self._session = session or requests.Session()
        self._timeout_seconds = timeout_seconds
        self._station_urls: Optional[list[str]] = None
        self._headers = {
            "Accept": "application/geo+json",
            "User-Agent": "redlink-controller-monitor/1.0 (github.com/kasikci/redlink-controller)",
        }

    def fetch(self) -> WeatherReading:
        station_urls = self._station_urls or self._resolve_station_urls()
        last_error: Optional[Exception] = None
        for station_url in station_urls[:3]:
            try:
                response = self._session.get(
                    f"{station_url.rstrip('/')}/observations/latest",
                    headers=self._headers,
                    timeout=self._timeout_seconds,
                )
                response.raise_for_status()
                properties = response.json().get("properties", {})
                temperature = properties.get("temperature") or {}
                value = temperature.get("value")
                if value is None:
                    raise ValueError("station observation has no temperature")
                temperature_f = _temperature_to_fahrenheit(
                    float(value), temperature.get("unitCode")
                )
                observed_at = _parse_timestamp(properties.get("timestamp"))
                station = station_url.rstrip("/").rsplit("/", 1)[-1]
                return WeatherReading(
                    temperature_f=temperature_f,
                    observed_at=observed_at,
                    station=station,
                )
            except (requests.RequestException, TypeError, ValueError) as exc:
                last_error = exc
        raise RuntimeError(f"no weather station returned a temperature: {last_error}")

    def _resolve_station_urls(self) -> list[str]:
        point_url = (
            "https://api.weather.gov/points/"
            f"{self._latitude:.4f},{self._longitude:.4f}"
        )
        response = self._session.get(
            point_url,
            headers=self._headers,
            timeout=self._timeout_seconds,
        )
        response.raise_for_status()
        stations_url = response.json().get("properties", {}).get("observationStations")
        if not stations_url:
            raise RuntimeError("NWS point response did not include observation stations")

        response = self._session.get(
            stations_url,
            headers=self._headers,
            timeout=self._timeout_seconds,
        )
        response.raise_for_status()
        station_urls = [
            feature.get("id")
            for feature in response.json().get("features", [])
            if feature.get("id")
        ]
        if not station_urls:
            raise RuntimeError("NWS returned no nearby observation stations")
        self._station_urls = station_urls
        return station_urls


class WeatherSampler:
    def __init__(self, provider: NWSWeatherProvider, interval_seconds: int) -> None:
        self._provider = provider
        self._interval_seconds = interval_seconds
        self._reading: Optional[WeatherReading] = None
        self._last_error: Optional[str] = None
        self._lock = threading.Lock()
        self._stop_event = threading.Event()
        self._thread: Optional[threading.Thread] = None

    def start(self) -> None:
        if self._thread and self._thread.is_alive():
            return
        self._stop_event.clear()
        self._thread = threading.Thread(target=self._run, daemon=True)
        self._thread.start()

    def stop(self) -> None:
        self._stop_event.set()
        if self._thread:
            self._thread.join(timeout=5)
        self._thread = None

    def current(self) -> Optional[WeatherReading]:
        with self._lock:
            return self._reading

    def last_error(self) -> Optional[str]:
        with self._lock:
            return self._last_error

    def _run(self) -> None:
        while not self._stop_event.is_set():
            try:
                reading = self._provider.fetch()
                with self._lock:
                    self._reading = reading
                    self._last_error = None
            except Exception as exc:  # pragma: no cover - network safety net
                logger.warning("Outdoor temperature refresh failed: %s", exc)
                with self._lock:
                    self._last_error = str(exc)
            self._stop_event.wait(self._interval_seconds)


class MonitoringStore:
    def __init__(self, path: Path, retention_days: int = 365) -> None:
        self._path = Path(path)
        self._path.parent.mkdir(parents=True, exist_ok=True)
        self._retention_days = retention_days
        self._last_pruned_at: Optional[float] = None
        self._lock = threading.Lock()
        self._initialize()

    def record(
        self,
        status: ThermostatStatus,
        config: AppConfig,
        controller_mode: Optional[str],
        action_kind: Optional[str],
        weather: Optional[WeatherReading],
        recorded_at: Optional[float] = None,
    ) -> None:
        timestamp = time.time() if recorded_at is None else recorded_at
        equipment_mode = _resolve_equipment_mode(
            status, config, controller_mode, action_kind
        )
        heat_target = (config.heat_on_below + config.heat_off_at) / 2
        cool_target = (config.cool_on_above + config.cool_off_at) / 2
        heat_band = max(0, (config.heat_off_at - config.heat_on_below) / 2)
        cool_band = max(0, (config.cool_on_above - config.cool_off_at) / 2)

        with self._lock, self._connect() as connection:
            previous = connection.execute(
                "SELECT * FROM samples ORDER BY recorded_at DESC LIMIT 1"
            ).fetchone()
            gap_limit = max(300, config.poll_interval_seconds * 3)
            if previous and timestamp - previous["recorded_at"] > gap_limit:
                gap_end = previous["recorded_at"] + config.poll_interval_seconds
                self._close_open_cycle(
                    connection,
                    ended_at=gap_end,
                    indoor_temperature=previous["indoor_temperature"],
                    outdoor_temperature=previous["outdoor_temperature"],
                    reason="data_gap",
                )

            connection.execute(
                """
                INSERT INTO samples (
                    recorded_at, indoor_temperature, outdoor_temperature,
                    outdoor_observed_at, outdoor_station, equipment_mode,
                    control_mode, heat_target, cool_target, heat_band, cool_band,
                    heat_on_below, heat_off_at, cool_on_above, cool_off_at,
                    enable_heat, enable_cool
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    timestamp,
                    status.temperature,
                    weather.temperature_f if weather else None,
                    weather.observed_at if weather else None,
                    weather.station if weather else None,
                    equipment_mode,
                    config.control_mode,
                    heat_target,
                    cool_target,
                    heat_band,
                    cool_band,
                    config.heat_on_below,
                    config.heat_off_at,
                    config.cool_on_above,
                    config.cool_off_at,
                    config.enable_heat,
                    config.enable_cool,
                ),
            )
            self._sync_cycle(
                connection,
                mode=equipment_mode,
                timestamp=timestamp,
                indoor_temperature=status.temperature,
                outdoor_temperature=weather.temperature_f if weather else None,
                config=config,
                action_kind=action_kind,
            )
            self._prune_if_needed(connection, timestamp)

    def dashboard(
        self,
        hours: int,
        now: Optional[float] = None,
        max_samples: int = 720,
    ) -> Dict[str, Any]:
        current_time = time.time() if now is None else now
        window_seconds = hours * 3600
        since = current_time - window_seconds
        with self._lock, self._connect() as connection:
            sample_rows = connection.execute(
                "SELECT * FROM samples WHERE recorded_at >= ? AND recorded_at <= ? "
                "ORDER BY recorded_at",
                (since, current_time),
            ).fetchall()
            cycle_rows = connection.execute(
                """
                SELECT * FROM cycles
                WHERE started_at <= ? AND COALESCE(ended_at, ?) >= ?
                ORDER BY started_at DESC
                """,
                (current_time, current_time, since),
            ).fetchall()
            latest_sample = connection.execute(
                "SELECT * FROM samples ORDER BY recorded_at DESC LIMIT 1"
            ).fetchone()
            latest_weather = connection.execute(
                "SELECT outdoor_temperature, outdoor_observed_at, outdoor_station "
                "FROM samples WHERE outdoor_temperature IS NOT NULL "
                "ORDER BY recorded_at DESC LIMIT 1"
            ).fetchone()

        cycles = [dict(row) for row in cycle_rows]
        heat_runtime = _runtime_for_mode(cycles, "heat", since, current_time)
        cool_runtime = _runtime_for_mode(cycles, "cool", since, current_time)
        triggered = [cycle for cycle in cycles if cycle["started_at"] >= since]
        durations = [
            max(0, min(cycle["ended_at"] or current_time, current_time) - cycle["started_at"])
            for cycle in triggered
        ]
        trigger_outdoor_temperatures = [
            cycle["start_outdoor_temperature"]
            for cycle in triggered
            if cycle["start_outdoor_temperature"] is not None
        ]
        total_runtime = heat_runtime + cool_runtime

        return {
            "generated_at": current_time,
            "hours": hours,
            "summary": {
                "runtime_seconds": total_runtime,
                "heat_runtime_seconds": heat_runtime,
                "cool_runtime_seconds": cool_runtime,
                "cycle_count": len(triggered),
                "heat_cycle_count": sum(1 for cycle in triggered if cycle["mode"] == "heat"),
                "cool_cycle_count": sum(1 for cycle in triggered if cycle["mode"] == "cool"),
                "average_cycle_seconds": sum(durations) / len(durations) if durations else 0,
                "average_outdoor_at_trigger": (
                    sum(trigger_outdoor_temperatures) / len(trigger_outdoor_temperatures)
                    if trigger_outdoor_temperatures
                    else None
                ),
                "duty_cycle_percent": (total_runtime / window_seconds) * 100,
            },
            "current_outdoor": dict(latest_weather) if latest_weather else None,
            "latest_sample": dict(latest_sample) if latest_sample else None,
            "samples": _downsample([dict(row) for row in sample_rows], max_samples),
            "cycles": cycles[:500],
        }

    def _initialize(self) -> None:
        with self._connect() as connection:
            connection.executescript(
                """
                PRAGMA journal_mode=WAL;
                CREATE TABLE IF NOT EXISTS samples (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    recorded_at REAL NOT NULL,
                    indoor_temperature REAL,
                    outdoor_temperature REAL,
                    outdoor_observed_at REAL,
                    outdoor_station TEXT,
                    equipment_mode TEXT,
                    control_mode TEXT NOT NULL,
                    heat_target REAL NOT NULL,
                    cool_target REAL NOT NULL,
                    heat_band REAL NOT NULL,
                    cool_band REAL NOT NULL,
                    heat_on_below REAL NOT NULL,
                    heat_off_at REAL NOT NULL,
                    cool_on_above REAL NOT NULL,
                    cool_off_at REAL NOT NULL,
                    enable_heat INTEGER NOT NULL,
                    enable_cool INTEGER NOT NULL
                );
                CREATE INDEX IF NOT EXISTS samples_recorded_at
                    ON samples(recorded_at);
                CREATE TABLE IF NOT EXISTS cycles (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    mode TEXT NOT NULL,
                    started_at REAL NOT NULL,
                    ended_at REAL,
                    end_reason TEXT,
                    start_indoor_temperature REAL,
                    end_indoor_temperature REAL,
                    start_outdoor_temperature REAL,
                    end_outdoor_temperature REAL,
                    target_temperature REAL NOT NULL,
                    band_degrees REAL NOT NULL,
                    on_threshold REAL NOT NULL,
                    off_threshold REAL NOT NULL,
                    control_mode TEXT NOT NULL
                );
                CREATE INDEX IF NOT EXISTS cycles_started_at
                    ON cycles(started_at);
                CREATE INDEX IF NOT EXISTS cycles_open
                    ON cycles(ended_at);
                """
            )

    def _connect(self) -> sqlite3.Connection:
        connection = sqlite3.connect(self._path, timeout=10)
        connection.row_factory = sqlite3.Row
        return connection

    def _sync_cycle(
        self,
        connection: sqlite3.Connection,
        mode: Optional[str],
        timestamp: float,
        indoor_temperature: Optional[float],
        outdoor_temperature: Optional[float],
        config: AppConfig,
        action_kind: Optional[str],
    ) -> None:
        open_cycle = connection.execute(
            "SELECT * FROM cycles WHERE ended_at IS NULL ORDER BY started_at DESC LIMIT 1"
        ).fetchone()
        if open_cycle and open_cycle["mode"] != mode:
            self._close_open_cycle(
                connection,
                ended_at=timestamp,
                indoor_temperature=indoor_temperature,
                outdoor_temperature=outdoor_temperature,
                reason=action_kind or "mode_change",
            )
            open_cycle = None
        if mode is None or open_cycle:
            return

        if mode == "heat":
            target = (config.heat_on_below + config.heat_off_at) / 2
            band = max(0, (config.heat_off_at - config.heat_on_below) / 2)
            on_threshold = config.heat_on_below
            off_threshold = config.heat_off_at
        else:
            target = (config.cool_on_above + config.cool_off_at) / 2
            band = max(0, (config.cool_on_above - config.cool_off_at) / 2)
            on_threshold = config.cool_on_above
            off_threshold = config.cool_off_at

        connection.execute(
            """
            INSERT INTO cycles (
                mode, started_at, start_indoor_temperature,
                start_outdoor_temperature, target_temperature, band_degrees,
                on_threshold, off_threshold, control_mode
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            (
                mode,
                timestamp,
                indoor_temperature,
                outdoor_temperature,
                target,
                band,
                on_threshold,
                off_threshold,
                config.control_mode,
            ),
        )

    def _close_open_cycle(
        self,
        connection: sqlite3.Connection,
        ended_at: float,
        indoor_temperature: Optional[float],
        outdoor_temperature: Optional[float],
        reason: str,
    ) -> None:
        connection.execute(
            """
            UPDATE cycles
            SET ended_at = ?, end_reason = ?, end_indoor_temperature = ?,
                end_outdoor_temperature = ?
            WHERE id = (
                SELECT id FROM cycles WHERE ended_at IS NULL
                ORDER BY started_at DESC LIMIT 1
            )
            """,
            (ended_at, reason, indoor_temperature, outdoor_temperature),
        )

    def _prune_if_needed(
        self, connection: sqlite3.Connection, timestamp: float
    ) -> None:
        if self._last_pruned_at is not None and timestamp - self._last_pruned_at < 86_400:
            return
        cutoff = timestamp - (self._retention_days * 86_400)
        connection.execute("DELETE FROM samples WHERE recorded_at < ?", (cutoff,))
        connection.execute(
            "DELETE FROM cycles WHERE ended_at IS NOT NULL AND ended_at < ?", (cutoff,)
        )
        self._last_pruned_at = timestamp


class MonitoringRecorder:
    def __init__(
        self,
        database_path: Path,
        latitude: float,
        longitude: float,
        location_label: str,
        weather_poll_seconds: int,
        retention_days: int,
    ) -> None:
        self._store = MonitoringStore(database_path, retention_days=retention_days)
        self._location = {
            "label": location_label,
            "latitude": latitude,
            "longitude": longitude,
        }
        self._weather = WeatherSampler(
            NWSWeatherProvider(latitude, longitude), weather_poll_seconds
        )

    def start(self) -> None:
        self._weather.start()

    def stop(self) -> None:
        self._weather.stop()

    def record(
        self,
        status: ThermostatStatus,
        config: AppConfig,
        controller_mode: Optional[str],
        action_kind: Optional[str],
    ) -> None:
        self._store.record(
            status,
            config,
            controller_mode=controller_mode,
            action_kind=action_kind,
            weather=self._weather.current(),
        )

    def dashboard(self, hours: int) -> Dict[str, Any]:
        result = self._store.dashboard(hours=hours)
        reading = self._weather.current()
        if reading:
            result["current_outdoor"] = asdict(reading)
        result["enabled"] = True
        result["location"] = self._location
        result["weather_error"] = self._weather.last_error()
        return result


def resolve_database_path(config_path: str, configured_path: str) -> Path:
    if configured_path:
        return Path(configured_path).expanduser()
    return Path(config_path).expanduser().resolve().parent / "monitoring.sqlite3"


def _resolve_equipment_mode(
    status: ThermostatStatus,
    config: AppConfig,
    controller_mode: Optional[str],
    action_kind: Optional[str],
) -> Optional[str]:
    if status.equipment_output_status == 0:
        return None
    if status.equipment_output_status == 1:
        return "heat"
    if status.equipment_output_status == 2:
        return "cool"

    if config.control_mode != "hysteresis":
        return None
    if action_kind in ("heat-idle", "cool-idle", "cancel"):
        return None
    if action_kind in ("heat", "cool"):
        return action_kind
    if controller_mode in ("heat", "cool"):
        return controller_mode

    heat_active = (
        config.enable_heat
        and config.heat_on_below != config.heat_off_at
        and _same_temperature(status.heat_setpoint, config.heat_off_at)
    )
    cool_active = (
        config.enable_cool
        and config.cool_on_above != config.cool_off_at
        and _same_temperature(status.cool_setpoint, config.cool_off_at)
    )
    if heat_active and not cool_active:
        return "heat"
    if cool_active and not heat_active:
        return "cool"
    return None


def _same_temperature(left: Optional[float], right: float) -> bool:
    return left is not None and abs(float(left) - right) < 0.001


def _runtime_for_mode(
    cycles: list[Dict[str, Any]], mode: str, since: float, now: float
) -> float:
    return sum(
        max(0, min(cycle["ended_at"] or now, now) - max(cycle["started_at"], since))
        for cycle in cycles
        if cycle["mode"] == mode
    )


def _downsample(samples: list[Dict[str, Any]], maximum: int) -> list[Dict[str, Any]]:
    if len(samples) <= maximum:
        return samples
    stride = math.ceil(len(samples) / maximum)
    reduced = samples[::stride]
    if reduced[-1]["id"] != samples[-1]["id"]:
        reduced.append(samples[-1])
    return reduced


def _temperature_to_fahrenheit(value: float, unit_code: Optional[str]) -> float:
    normalized = (unit_code or "").lower()
    if normalized.endswith("degc"):
        return (value * 9 / 5) + 32
    if normalized.endswith("degf"):
        return value
    raise ValueError(f"unsupported temperature unit: {unit_code}")


def _parse_timestamp(value: Optional[str]) -> float:
    if not value:
        return time.time()
    return datetime.fromisoformat(value.replace("Z", "+00:00")).timestamp()
