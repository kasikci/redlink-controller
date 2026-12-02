import json

from redlink_controller.config import AppConfig, ensure_config, load_config, save_config, update_config, validate_config


def test_save_and_load_roundtrip(tmp_path) -> None:
    path = tmp_path / "config.json"
    config = AppConfig(username="u", password="p", device_id=123)
    save_config(config, str(path))

    loaded = load_config(str(path))
    assert loaded.username == "u"
    assert loaded.password == "p"
    assert loaded.device_id == 123


def test_update_config_merges(tmp_path) -> None:
    path = tmp_path / "config.json"
    ensure_config(str(path))

    update_config(str(path), {"username": "u", "device_id": 456})
    updated = load_config(str(path))
    assert updated.username == "u"
    assert updated.device_id == 456


def test_load_config_reads_override_schedule(tmp_path) -> None:
    path = tmp_path / "config.json"
    config = AppConfig(override_schedule=True)
    save_config(config, str(path))

    loaded = load_config(str(path))
    assert loaded.override_schedule is True


def test_load_config_reads_control_mode(tmp_path) -> None:
    path = tmp_path / "config.json"
    config = AppConfig(control_mode="schedule")
    save_config(config, str(path))

    loaded = load_config(str(path))
    assert loaded.control_mode == "schedule"


def test_load_config_infers_control_mode_from_hysteresis_enabled(tmp_path) -> None:
    path = tmp_path / "config.json"
    with open(path, "w", encoding="utf-8") as handle:
        json.dump({"hysteresis_enabled": False}, handle)
        handle.write("\n")

    loaded = load_config(str(path))
    assert loaded.control_mode == "schedule"
    assert loaded.hysteresis_band == 1


def test_validate_config_rejects_invalid_control_mode() -> None:
    config = AppConfig(control_mode="invalid")
    errors = validate_config(config)
    assert "control_mode must be 'hysteresis', 'manual', or 'schedule'" in errors


def test_validate_config_accepts_manual_control_mode() -> None:
    config = AppConfig(control_mode="manual")
    errors = validate_config(config)
    assert errors == []


def test_validate_config_flags_thresholds() -> None:
    config = AppConfig(heat_on_below=72.0, heat_off_at=70.0)
    errors = validate_config(config)
    assert "heat_on_below must not exceed heat_off_at" in errors


def test_zero_hysteresis_band_allows_equal_thresholds() -> None:
    config = AppConfig(
        hysteresis_band=0,
        heat_on_below=70.0,
        heat_off_at=70.0,
        cool_on_above=70.0,
        cool_off_at=70.0,
    )

    assert validate_config(config) == []


def test_hysteresis_band_must_be_between_zero_and_three() -> None:
    config = AppConfig(hysteresis_band=4)

    assert "hysteresis_band must be between 0 and 3" in validate_config(config)


def test_monitoring_config_is_loaded_and_validated(tmp_path) -> None:
    path = tmp_path / "config.json"
    with open(path, "w", encoding="utf-8") as handle:
        json.dump(
            {
                "monitoring_enabled": True,
                "outdoor_location": "98115",
                "weather_poll_seconds": 30,
                "monitoring_retention_days": 0,
            },
            handle,
        )

    config = load_config(str(path))
    errors = validate_config(config)

    assert config.monitoring_enabled is True
    assert config.outdoor_location == "98115"
    assert "weather_poll_seconds must be at least 60" in errors
    assert "monitoring_retention_days must be positive" in errors
