"""The Mac's custom planner never borrows another provider's credentials."""

import asyncio

import httpx
import pytest

from freefall.config import Config
from freefall.providers import get_provider


@pytest.mark.parametrize("api", ["chat", "responses"])
@pytest.mark.parametrize("custom_key", [None, "custom-test-key"])
def test_app_custom_endpoint(monkeypatch, api, custom_key):
    base = "https://gateway.example/v1"
    monkeypatch.setenv("FREEFALL_OPENAI_COMPATIBLE_BASE_URL", base)
    monkeypatch.setenv("OPENAI_API_KEY", "speech-only")
    monkeypatch.setenv("FREEFALL_APP_CUSTOM_API", api)
    monkeypatch.delenv("FREEFALL_CUSTOM_API_KEY", raising=False)
    if custom_key:
        monkeypatch.setenv("FREEFALL_CUSTOM_API_KEY", custom_key)
    cfg = Config()
    cfg.key_envs["openai-compatible"] = ["OPENAI_API_KEY"]
    provider = get_provider("openai-compatible:vision", cfg)
    assert provider.name == "openai-compatible:vision"
    assert cfg.api_key("openai") == "speech-only"
    if api == "chat":
        assert provider.base_url == base
        assert provider.headers().get("authorization") == (f"Bearer {custom_key}" if custom_key else None)
        return

    def respond(request):
        assert str(request.url) == base + "/responses"
        assert request.headers.get("authorization") == (f"Bearer {custom_key}" if custom_key else None)
        return httpx.Response(200, text='data: {"type":"response.output_text.delta","delta":"OK"}\n\ndata: [DONE]\n\n')

    async def run():
        client = httpx.AsyncClient(transport=httpx.MockTransport(respond))
        monkeypatch.setattr(httpx, "AsyncClient", lambda **kwargs: client)
        assert [part async for part in provider.stream([])] == ["OK"]

    asyncio.run(run())
