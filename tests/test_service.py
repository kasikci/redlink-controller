import time
from unittest.mock import Mock

from redlink_controller.config import AppConfig, load_config, save_config
from redlink_controller.hysteresis import HysteresisAction
from redlink_controller.models import ThermostatStatus
from redlink_controller.service import HysteresisService, _is_hold_active


def test_is_hold_active_with_hold_until() -> None:
    status = ThermostatStatus(
        temperature=70.0,
        humidity=40,
        cool_setpoint=76,
        heat_setpoint=68,
        hold_until="11:00 PM",
        status_cool=0,
        status_heat=0,
        fan_mode=0,
        raw={},
    )
    assert _is_hold_active(status) is True


def test_is_hold_active_with_status_flags() -> None:
    status = ThermostatStatus(
        temperature=70.0,
        humidity=40,
        cool_setpoint=76,
        heat_setpoint=68,
        hold_until=None,
        status_cool=1,
        status_heat=0,
        fan_mode=0,
        raw={},
    )
    assert _is_hold_active(status) is True


def test_hysteresis_heat_action_uses_permanent_hold() -> None:
    service = HysteresisService("unused.json")
    service._client = Mock()
    service._last_login_at = time.time()

    service._apply_action(
        AppConfig(), HysteresisAction(kind="heat", setpoint=71)
    )

    service._client.set_heat_permanent_hold.assert_called_once_with(71)
    service._client.set_heat_setpoint.assert_not_called()


def test_hysteresis_cool_action_uses_permanent_hold() -> None:
    service = HysteresisService("unused.json")
    service._client = Mock()
    service._last_login_at = time.time()

    service._apply_action(
        AppConfig(), HysteresisAction(kind="cool", setpoint=74)
    )

    service._client.set_cool_permanent_hold.assert_called_once_with(74)
    service._client.set_cool_setpoint.assert_not_called()


def test_configuration_update_is_visible_immediately(tmp_path) -> None:
    path = tmp_path / "config.json"
    save_config(AppConfig(heat_on_below=69.0, heat_off_at=71.0), str(path))
    service = HysteresisService(str(path))
    service._load_config()

    service.update_configuration(
        {"heat_on_below": 70.0, "heat_off_at": 72.0}
    )

    config = service.get_snapshot()["config"]
    assert config["heat_on_below"] == 70.0
    assert config["heat_off_at"] == 72.0
    assert service._wake_event.is_set()


def test_manual_heat_command_switches_mode_and_keeps_timed_hold(tmp_path) -> None:
    path = tmp_path / "config.json"
    config = AppConfig(
        username="user",
        password="password",
        device_id=123,
        control_mode="hysteresis",
    )
    save_config(config, str(path))
    service = HysteresisService(str(path))
    service._client = Mock()
    service._client_key = (
        config.username,
        config.password,
        config.device_id,
        config.base_url,
        config.time_offset_minutes,
        config.timeout_seconds,
    )
    service._last_login_at = time.time()

    service.apply_manual_command(
        "heat", {"setpoint": 75, "hold_minutes": 90}
    )

    assert load_config(str(path)).control_mode == "manual"
    service._client.set_heat_setpoint.assert_called_once_with(
        75, hold_minutes=90
    )
    service._client.set_heat_permanent_hold.assert_not_called()


def test_monitoring_records_controller_mode_and_action() -> None:
    service = HysteresisService("unused.json")
    service._monitoring = Mock()
    service._state.mode = "heat"
    config = AppConfig(control_mode="hysteresis")
    status = ThermostatStatus(
        temperature=69,
        humidity=40,
        cool_setpoint=76,
        heat_setpoint=71,
        hold_until=None,
        status_cool=2,
        status_heat=2,
        fan_mode=0,
        raw={},
    )
    action = HysteresisAction(kind="heat", setpoint=71)

    service._record_monitoring(status, config, action)

    service._monitoring.record.assert_called_once_with(
        status,
        config,
        controller_mode="heat",
        action_kind="heat",
    )
