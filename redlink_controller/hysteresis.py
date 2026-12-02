from dataclasses import dataclass
from typing import Optional

from .config import AppConfig


@dataclass
class ControllerState:
    mode: Optional[str] = None
    last_action: Optional[str] = None


@dataclass
class HysteresisAction:
    kind: str
    setpoint: Optional[float] = None


def decide_action(
    temperature: Optional[float],
    config: AppConfig,
    state: ControllerState,
    heat_setpoint: Optional[float] = None,
    cool_setpoint: Optional[float] = None,
    status_heat: Optional[int] = None,
    status_cool: Optional[int] = None,
) -> Optional[HysteresisAction]:
    if temperature is None:
        return None
    if config.control_mode != "hysteresis":
        return None

    permanent_hold_required = _permanent_hold_required(status_heat, status_cool)

    if config.enable_heat and temperature <= config.heat_on_below:
        if (
            heat_setpoint != config.heat_off_at
            or permanent_hold_required
            or state.mode != "heat"
            or state.last_action != "heat"
        ):
            return HysteresisAction(kind="heat", setpoint=config.heat_off_at)

    if config.enable_cool and temperature >= config.cool_on_above:
        if (
            cool_setpoint != config.cool_off_at
            or permanent_hold_required
            or state.mode != "cool"
            or state.last_action != "cool"
        ):
            return HysteresisAction(kind="cool", setpoint=config.cool_off_at)

    if config.enable_heat and temperature >= config.heat_off_at:
        if (
            heat_setpoint != config.heat_on_below
            or permanent_hold_required
            or state.mode == "heat"
            or state.last_action == "heat"
        ):
            return HysteresisAction(kind="heat-idle", setpoint=config.heat_on_below)

    if config.enable_cool and temperature <= config.cool_off_at:
        if (
            cool_setpoint != config.cool_on_above
            or permanent_hold_required
            or state.mode == "cool"
            or state.last_action == "cool"
        ):
            return HysteresisAction(kind="cool-idle", setpoint=config.cool_on_above)

    mode = _resolve_mode(state, config, heat_setpoint, cool_setpoint)
    if mode == "heat" and not config.enable_heat:
        return HysteresisAction(kind="cancel")
    if mode == "cool" and not config.enable_cool:
        return HysteresisAction(kind="cancel")

    override_action = _decide_hold_override_action(
        temperature,
        config,
        state,
        heat_setpoint,
        cool_setpoint,
        permanent_hold_required,
    )
    if override_action:
        return override_action

    return None


def _permanent_hold_required(
    status_heat: Optional[int],
    status_cool: Optional[int],
) -> bool:
    status_is_known = status_heat is not None or status_cool is not None
    return status_is_known and (status_heat != 2 or status_cool != 2)


def _resolve_mode(
    state: ControllerState,
    config: AppConfig,
    heat_setpoint: Optional[float],
    cool_setpoint: Optional[float],
) -> Optional[str]:
    heat_active = heat_setpoint == config.heat_off_at if heat_setpoint is not None else False
    cool_active = cool_setpoint == config.cool_off_at if cool_setpoint is not None else False

    if heat_active and not cool_active:
        return "heat"
    if cool_active and not heat_active:
        return "cool"
    if heat_active and cool_active:
        return state.mode

    if state.mode == "heat" and heat_setpoint is not None and heat_setpoint != config.heat_off_at:
        return None
    if state.mode == "cool" and cool_setpoint is not None and cool_setpoint != config.cool_off_at:
        return None

    return state.mode


def _decide_hold_override_action(
    temperature: Optional[float],
    config: AppConfig,
    state: ControllerState,
    heat_setpoint: Optional[float],
    cool_setpoint: Optional[float],
    permanent_hold_required: bool,
) -> Optional[HysteresisAction]:
    if config.control_mode != "hysteresis":
        return None

    if state.last_action in ("heat", "heat-idle"):
        expected = (
            config.heat_off_at
            if state.last_action == "heat"
            else config.heat_on_below
        )
        if heat_setpoint != expected or permanent_hold_required:
            return HysteresisAction(kind=state.last_action, setpoint=expected)

    if state.last_action in ("cool", "cool-idle"):
        expected = (
            config.cool_off_at
            if state.last_action == "cool"
            else config.cool_on_above
        )
        if cool_setpoint != expected or permanent_hold_required:
            return HysteresisAction(kind=state.last_action, setpoint=expected)

    if state.mode == "heat" and (
        heat_setpoint != config.heat_off_at or permanent_hold_required
    ):
        return HysteresisAction(kind="heat", setpoint=config.heat_off_at)

    if state.mode == "cool" and (
        cool_setpoint != config.cool_off_at or permanent_hold_required
    ):
        return HysteresisAction(kind="cool", setpoint=config.cool_off_at)

    if state.mode in ("heat", "cool"):
        return None

    if temperature is None:
        return None

    if config.enable_heat and not config.enable_cool:
        if heat_setpoint != config.heat_on_below or permanent_hold_required:
            return HysteresisAction(kind="heat-idle", setpoint=config.heat_on_below)
        return None

    if config.enable_cool and not config.enable_heat:
        if cool_setpoint != config.cool_on_above or permanent_hold_required:
            return HysteresisAction(kind="cool-idle", setpoint=config.cool_on_above)
        return None

    if config.enable_heat and config.enable_cool:
        heat_delta = abs(temperature - config.heat_on_below)
        cool_delta = abs(temperature - config.cool_on_above)
        if heat_delta <= cool_delta:
            if heat_setpoint != config.heat_on_below or permanent_hold_required:
                return HysteresisAction(
                    kind="heat-idle", setpoint=config.heat_on_below
                )
        else:
            if cool_setpoint != config.cool_on_above or permanent_hold_required:
                return HysteresisAction(
                    kind="cool-idle", setpoint=config.cool_on_above
                )

    return None


def apply_action(state: ControllerState, action: Optional[HysteresisAction]) -> None:
    if action is None:
        return
    if action.kind == "heat":
        state.mode = "heat"
    elif action.kind == "cool":
        state.mode = "cool"
    elif action.kind in ("heat-idle", "cool-idle", "cancel"):
        state.mode = None
    state.last_action = action.kind
