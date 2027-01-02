import importlib.util
import re
import threading
import time
from pathlib import Path
from urllib.parse import urlparse

import streamlink.plugins
from streamlink.logger import getLogger
from streamlink.session.http import SSLContextAdapter

log = getLogger(__name__)

_TOKEN_RE = re.compile(r"^(https?://[^/]+/)([^/]+)(/.*)$")
_REFRESH_COOLDOWN_SECS = 10.0


def _load_builtin_atresplayer():
    builtin_path = Path(streamlink.plugins.__path__[0]) / "atresplayer.py"
    spec = importlib.util.spec_from_file_location("_builtin_atresplayer", builtin_path)
    assert spec and spec.loader
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod.AtresPlayer


_BuiltinAtresPlayer = _load_builtin_atresplayer()


def _extract_token(url: str) -> tuple[str, str] | None:
    match = _TOKEN_RE.match(url)
    if not match:
        return None
    return urlparse(url).netloc, match.group(2)


def _replace_token(url: str, new_token: str) -> str:
    match = _TOKEN_RE.match(url)
    if not match:
        return url
    return f"{match.group(1)}{new_token}{match.group(3)}"


class AtresPlayerCDNAdapter(SSLContextAdapter):
    """Refreshes signed Atresmedia CDN tokens when Fastly returns HTTP 492."""

    def __init__(
        self,
        session,
        video_api_url: str,
        cdn_host: str,
        initial_token: str,
        **kwargs,
    ):
        super().__init__(**kwargs)
        self._session = session
        self._video_api_url = video_api_url
        self._cdn_host = cdn_host
        self._token = initial_token
        self._lock = threading.Lock()
        self._last_refresh = 0.0

    def _refresh_token(self, failed_token: str) -> str | None:
        with self._lock:
            if self._token != failed_token:
                return self._token
            now = time.monotonic()
            if now - self._last_refresh < _REFRESH_COOLDOWN_SECS:
                return None
            self._last_refresh = now
            res = self._session.http.get(
                self._video_api_url,
                acceptable_status=(200, 403),
            )
            for src in res.json().get("sourcesLive", []):
                extracted = _extract_token(src.get("src", ""))
                if extracted and extracted[0] == self._cdn_host:
                    self._token = extracted[1]
                    log.info("Refreshed CDN token for %s", self._cdn_host)
                    return self._token
            return None

    def send(self, request, *args, **kwargs):
        if request.url:
            request.url = _replace_token(request.url, self._token)
        response = super().send(request, *args, **kwargs)
        if response.status_code == 492 and request.url:
            log.warning(
                "HTTP 492 on %s (x-token-msg=%r, x-served-by=%r); refreshing token",
                self._cdn_host,
                response.headers.get("x-token-msg"),
                response.headers.get("x-served-by"),
            )
            extracted = _extract_token(request.url)
            failed_token = extracted[1] if extracted else ""
            new_token = self._refresh_token(failed_token)
            if new_token and new_token != failed_token:
                response.close()
                retry_req = request.copy()
                retry_req.url = _replace_token(request.url, new_token)
                return super().send(retry_req, *args, **kwargs)
        return response


class AtresPlayer(_BuiltinAtresPlayer):
    """Wraps upstream AtresPlayer to mount AtresPlayerCDNAdapter on the live CDN."""

    def _get_streams(self):
        http = self.session.http
        orig_request = http.request

        def capture_sources(method, url, *args, **kwargs):
            res = orig_request(method, url, *args, **kwargs)
            if isinstance(res, dict) and "sourcesLive" in res:
                http.request = orig_request
                for _, src in sorted(
                    res["sourcesLive"],
                    key=lambda s: self._stream_priorities.get(s[0], -1),
                    reverse=True,
                ):
                    extracted = _extract_token(src)
                    if extracted:
                        cdn_host, token = extracted
                        adapter = AtresPlayerCDNAdapter(
                            self.session,
                            url,
                            cdn_host,
                            token,
                        )
                        http.mount(f"https://{cdn_host}/", adapter)
                        break
            return res

        http.request = capture_sources
        try:
            yield from super()._get_streams()
        finally:
            http.request = orig_request


__plugin__ = AtresPlayer
