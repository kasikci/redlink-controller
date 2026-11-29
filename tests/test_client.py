from unittest.mock import Mock

import pytest
import requests

from redlink_controller.client import RedlinkClient
from redlink_controller.exceptions import RequestError


def test_login_wraps_network_timeout_as_request_error() -> None:
    session = Mock()
    session.get.side_effect = requests.Timeout("portal timed out")
    client = RedlinkClient(
        username="user@example.com",
        password="password",
        device_id=123,
        session=session,
    )

    with pytest.raises(RequestError, match="login request failed"):
        client.login()


def test_login_wraps_submit_timeout_as_request_error() -> None:
    session = Mock()
    session.get.return_value = Mock(status_code=200, text="")
    session.post.side_effect = requests.Timeout("portal timed out")
    client = RedlinkClient(
        username="user@example.com",
        password="password",
        device_id=123,
        session=session,
    )

    with pytest.raises(RequestError, match="login request failed"):
        client.login()
