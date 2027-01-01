"""Error reports must not carry what people wrote."""

from __future__ import annotations

import sentry_sdk
from fastapi import FastAPI, Request
from fastapi.testclient import TestClient
from sentry_sdk.transport import Transport

from backend.app.core import sentry as sentry_module


# Put together at run time: reports quote lines of source code, and this file is one of them.
SECRET = "-".join(["geheimer", "brief", "4711"])


class _Collector(Transport):
    def __init__(self) -> None:
        super().__init__({"dsn": "https://key@example.org/1"})
        self.sent: list[str] = []

    def capture_envelope(self, envelope) -> None:
        self.sent.append(envelope.serialize().decode("utf-8", "replace"))


def test_a_failed_request_is_reported_without_its_body(monkeypatch):
    collector = _Collector()
    settings = sentry_module.get_settings().model_copy(update={"SENTRY_DSN": "https://key@example.org/1"})
    monkeypatch.setattr(sentry_module, "get_settings", lambda: settings)
    original = sentry_sdk.init
    monkeypatch.setattr(sentry_module.sentry_sdk, "init", lambda **kw: original(**kw, transport=collector))
    try:
        sentry_module.init_sentry()
        app = FastAPI()

        @app.post("/fail")
        async def fail(request: Request):
            letter = (await request.json())["letter"]
            raise RuntimeError(f"provider failed after {len(letter)} characters")

        client = TestClient(app, raise_server_exceptions=False)
        assert client.post("/fail", json={"letter": SECRET}).status_code == 500
        sentry_sdk.flush()
    finally:
        original(dsn=None)
    report = "\n".join(collector.sent)
    assert "provider failed after" in report
    assert SECRET not in report
