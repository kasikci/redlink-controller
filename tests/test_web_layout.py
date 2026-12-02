from html.parser import HTMLParser
from pathlib import Path


class _ButtonCollector(HTMLParser):
    def __init__(self) -> None:
        super().__init__()
        self.ancestors: list[dict[str, str | None]] = []
        self.buttons: list[tuple[dict[str, str | None], list[dict[str, str | None]]]] = []
        self.links: list[tuple[dict[str, str | None], list[dict[str, str | None]]]] = []

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        attributes = dict(attrs)
        if tag == "button":
            self.buttons.append((attributes, self.ancestors.copy()))
        if tag == "a":
            self.links.append((attributes, self.ancestors.copy()))
        if tag not in {"input", "link", "meta"}:
            self.ancestors.append(attributes)

    def handle_endtag(self, tag: str) -> None:
        if tag not in {"input", "link", "meta"}:
            self.ancestors.pop()


def test_settings_button_opens_settings_from_thermostat_card() -> None:
    parser = _ButtonCollector()
    parser.feed(Path("web/index.html").read_text())

    settings_buttons = [
        (attributes, ancestors)
        for attributes, ancestors in parser.buttons
        if attributes.get("data-open-dialog") == "settings-dialog"
    ]

    assert len(settings_buttons) == 1
    attributes, ancestors = settings_buttons[0]
    assert attributes.get("id") == "settings-button"
    assert any("thermostat-card" in (ancestor.get("class") or "").split() for ancestor in ancestors)
    assert not any(ancestor.get("id") == "controller-menu" for ancestor in ancestors)


def test_controller_menu_links_to_monitoring_dashboard() -> None:
    parser = _ButtonCollector()
    parser.feed(Path("web/index.html").read_text())

    monitoring_links = [
        ancestors
        for attributes, ancestors in parser.links
        if attributes.get("href") == "/monitoring.html"
    ]

    assert len(monitoring_links) == 1
    assert any(
        ancestor.get("id") == "controller-menu"
        for ancestor in monitoring_links[0]
    )


def test_monitoring_chart_distinguishes_heat_and_cool_runtime() -> None:
    monitoring_html = Path("web/monitoring.html").read_text()

    assert "Heat running" in monitoring_html
    assert "Cool running" in monitoring_html
    assert ">Running</span>" not in monitoring_html
