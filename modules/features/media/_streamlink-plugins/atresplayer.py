import importlib.util
import re
import threading
import time
from pathlib import Path
from urllib.parse import urlparse

import requests
import streamlink.plugins
from streamlink.logger import getLogger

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


class AtresPlayer(_BuiltinAtresPlayer):
    """Wraps upstream AtresPlayer to refresh signed CDN tokens on HTTP 492."""

    def _get_streams(self):
        http = self.session.http
        orig_request = http.request

        lock = threading.Lock()
        state = {
            "video_api_url": None,
            "cdn_host": None,
            "token": None,
            "last_refresh": 0.0,
        }

        def refresh_token(failed_token: str) -> str | None:
            with lock:
                if state["token"] and state["token"] != failed_token:
                    return state["token"]
                now = time.monotonic()
                if now - state["last_refresh"] < _REFRESH_COOLDOWN_SECS:
                    return None
                if not state["video_api_url"]:
                    return None
                state["last_refresh"] = now
                res = orig_request(
                    "GET",
                    state["video_api_url"],
                    acceptable_status=(200, 403),
                )
                data = res.json()
                for src in data.get("sourcesLive", []):
                    extracted = _extract_token(src.get("src", ""))
                    if extracted and extracted[0] == state["cdn_host"]:
                        state["token"] = extracted[1]
                        log.info("Refreshed CDN token for %s", state["cdn_host"])
                        return state["token"]
                return None

        def request_with_refresh(method, url, *args, **kwargs):
            if isinstance(url, str) and state["cdn_host"] and state["token"]:
                if urlparse(url).netloc == state["cdn_host"]:
                    url = _replace_token(url, state["token"])

            try:
                res = orig_request(method, url, *args, **kwargs)
            except Exception as err:
                cause = getattr(err, "err", None) or err.__cause__
                resp = getattr(cause, "response", None)
                if (
                    isinstance(cause, requests.HTTPError)
                    and resp is not None
                    and resp.status_code == 492
                    and isinstance(url, str)
                    and state["cdn_host"]
                    and urlparse(url).netloc == state["cdn_host"]
                ):
                    log.warning(
                        "HTTP 492 on %s (x-token-msg=%r, x-served-by=%r); refreshing token",
                        state["cdn_host"],
                        resp.headers.get("x-token-msg"),
                        resp.headers.get("x-served-by"),
                    )
                    extracted = _extract_token(url)
                    failed_token = extracted[1] if extracted else ""
                    new_token = refresh_token(failed_token)
                    if new_token and new_token != failed_token:
                        retry_url = _replace_token(url, new_token)
                        return orig_request(method, retry_url, *args, **kwargs)
                raise

            if isinstance(res, dict) and "sourcesLive" in res:
                state["video_api_url"] = url
                for _, src in sorted(
                    res["sourcesLive"],
                    key=lambda s: self._stream_priorities.get(s[0], -1),
                    reverse=True,
                ):
                    extracted = _extract_token(src)
                    if extracted:
                        state["cdn_host"], state["token"] = extracted
                        break

            return res

        http.request = request_with_refresh
        return super()._get_streams()


__plugin__ = AtresPlayer
