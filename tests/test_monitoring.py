from datetime import datetime, timezone

import pytest

from redlink_controller.config import AppConfig
from redlink_controller.models import ThermostatStatus
from redlink_controller.monitoring import (
    MonitoringStore,
    NWSWeatherProvider,
    WeatherReading,
)


def make_status(
    temperature: float,
    heat_setpoint: float = 69,
    cool_setpoint: float = 76,
) -> ThermostatStatus:
    return ThermostatStatus(
        temperature=temperature,
        humidity=40,
        cool_setpoint=cool_setpoint,
        heat_setpoint=heat_setpoint,
        hold_until=None,
        status_cool=2,
        status_heat=2,
        fan_mode=0,
        raw={},
    )


def test_store_records_heat_cycle_with_trigger_settings(tmp_path) -> None:
    store = MonitoringStore(tmp_path / "monitoring.sqlite3")
    config = AppConfig(
        control_mode="hysteresis",
        enable_heat=True,
        enable_cool=False,
        heat_on_below=69,
        heat_off_at=71,
        poll_interval_seconds=60,
    )

    store.record(
        make_status(69, heat_setpoint=71),
        config,
        controller_mode="heat",
        action_kind="heat",
        weather=WeatherReading(temperature_f=42, observed_at=995, station="KSEA"),
        recorded_at=1_000,
    )
    store.record(
        make_status(70, heat_setpoint=71),
        config,
        controller_mode="heat",
        action_kind=None,
        weather=WeatherReading(temperature_f=42.5, observed_at=1_290, station="KSEA"),
        recorded_at=1_300,
    )
    store.record(
        make_status(71, heat_setpoint=69),
        config,
        controller_mode=None,
        action_kind="heat-idle",
        weather=WeatherReading(temperature_f=43, observed_at=1_590, station="KSEA"),
        recorded_at=1_600,
    )

    dashboard = store.dashboard(hours=1, now=1_600)

    assert dashboard["summary"]["heat_cycle_count"] == 1
    assert dashboard["summary"]["heat_runtime_seconds"] == 600
    assert dashboard["summary"]["average_cycle_seconds"] == 600
    assert dashboard["summary"]["average_outdoor_at_trigger"] == 42
    assert dashboard["samples"][-1]["outdoor_temperature"] == 43
    cycle = dashboard["cycles"][0]
    assert cycle["mode"] == "heat"
    assert cycle["target_temperature"] == 70
    assert cycle["band_degrees"] == 1
    assert cycle["on_threshold"] == 69
    assert cycle["off_threshold"] == 71
    assert cycle["start_outdoor_temperature"] == 42
    assert cycle["end_outdoor_temperature"] == 43


def test_store_prefers_actual_equipment_output_over_controller_demand(tmp_path) -> None:
    store = MonitoringStore(tmp_path / "monitoring.sqlite3")
    config = AppConfig(
        control_mode="hysteresis",
        enable_heat=True,
        enable_cool=False,
        heat_on_below=67,
        heat_off_at=71,
    )
    heating = make_status(69)
    heating.equipment_output_status = 1
    idle = make_status(70)
    idle.equipment_output_status = 0

    store.record(
        heating,
        config,
        controller_mode=None,
        action_kind="heat-idle",
        weather=None,
        recorded_at=1_000,
    )
    store.record(
        idle,
        config,
        controller_mode="heat",
        action_kind="heat",
        weather=None,
        recorded_at=1_120,
    )

    dashboard = store.dashboard(hours=1, now=1_120)

    assert dashboard["summary"]["heat_cycle_count"] == 1
    assert dashboard["summary"]["heat_runtime_seconds"] == 120
    assert dashboard["cycles"][0]["ended_at"] == 1_120


def test_store_splits_open_cycle_across_monitoring_gap(tmp_path) -> None:
    path = tmp_path / "monitoring.sqlite3"
    config = AppConfig(
        control_mode="hysteresis",
        enable_heat=True,
        enable_cool=False,
        heat_on_below=69,
        heat_off_at=71,
        poll_interval_seconds=60,
    )
    first = MonitoringStore(path)
    first.record(
        make_status(69, heat_setpoint=71),
        config,
        controller_mode="heat",
        action_kind="heat",
        weather=None,
        recorded_at=1_000,
    )
    first.record(
        make_status(69.5, heat_setpoint=71),
        config,
        controller_mode="heat",
        action_kind=None,
        weather=None,
        recorded_at=1_060,
    )

    restarted = MonitoringStore(path)
    restarted.record(
        make_status(70, heat_setpoint=71),
        config,
        controller_mode="heat",
        action_kind=None,
        weather=None,
        recorded_at=1_600,
    )

    dashboard = restarted.dashboard(hours=1, now=1_600)
    assert len(dashboard["cycles"]) == 2
    closed_cycle = dashboard["cycles"][1]
    assert closed_cycle["ended_at"] == 1_120
    assert closed_cycle["end_reason"] == "data_gap"
    assert dashboard["cycles"][0]["ended_at"] is None


class FakeResponse:
    def __init__(self, payload):
        self.payload = payload

    def raise_for_status(self) -> None:
        return None

    def json(self):
        return self.payload


class FakeSession:
    def __init__(self, payloads) -> None:
        self.payloads = list(payloads)
        self.urls = []

    def get(self, url, **kwargs):
        self.urls.append(url)
        return FakeResponse(self.payloads.pop(0))


def test_nws_provider_resolves_station_and_converts_temperature() -> None:
    observed_at = datetime(2026, 12, 1, 18, 0, tzinfo=timezone.utc)
    session = FakeSession(
        [
            {"properties": {"observationStations": "https://api.weather.gov/stations"}},
            {"features": [{"id": "https://api.weather.gov/stations/KSEA"}]},
            {
                "properties": {
                    "timestamp": observed_at.isoformat(),
                    "temperature": {"value": 10, "unitCode": "wmoUnit:degC"},
                }
            },
        ]
    )
    provider = NWSWeatherProvider(47.6967, -122.3016, session=session)

    reading = provider.fetch()

    assert reading.temperature_f == pytest.approx(50)
    assert reading.observed_at == observed_at.timestamp()
    assert reading.station == "KSEA"
    assert session.urls[-1].endswith("/stations/KSEA/observations/latest")
