from __future__ import annotations

import hashlib
from typing import Any, Callable, Coroutine

from fastapi import Request, Response
from fastapi.routing import APIRoute


def _matches(header: str | None, etag: str) -> bool:
    if not header:
        return False
    # Weak comparison, RFC 9110: proxies turn "x" into W/"x" when they compress.
    wanted = {item.strip().removeprefix("W/") for item in header.split(",")}
    return "*" in wanted or etag.removeprefix("W/") in wanted


class CacheableRoute(APIRoute):
    """GET answers carry an ETag, and a phone that already has the same content gets an empty 304.

    The mark comes from the finished body, so it is right whatever the answer was built from."""

    def get_route_handler(self) -> Callable[[Request], Coroutine[Any, Any, Response]]:
        handler = super().get_route_handler()

        async def cacheable(request: Request) -> Response:
            response = await handler(request)
            if request.method != "GET" or response.status_code != 200 or not hasattr(response, "body"):
                return response
            etag = f'W/"{hashlib.sha256(response.body).hexdigest()[:32]}"'
            # Administrators see drafts under the same address.
            signed_in = "authorization" in request.headers
            headers = {
                "ETag": etag,
                "Cache-Control": "private, no-cache" if signed_in else "public, max-age=60, stale-while-revalidate=300",
                "Vary": "Authorization",
            }
            if _matches(request.headers.get("if-none-match"), etag):
                return Response(status_code=304, headers=headers)
            response.headers.update(headers)
            return response

        return cacheable
