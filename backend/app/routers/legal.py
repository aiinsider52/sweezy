from __future__ import annotations

from fastapi import APIRouter
from fastapi.responses import HTMLResponse, RedirectResponse


router = APIRouter()


# The app and App Store Connect link here; the texts themselves live on the website only.
@router.get("/legal/privacy", include_in_schema=False)
def privacy_policy() -> RedirectResponse:
    return RedirectResponse("https://www.sweezy.world/privacy", status_code=302)


@router.get("/legal/terms", include_in_schema=False)
def terms_of_use() -> RedirectResponse:
    return RedirectResponse("https://www.sweezy.world/terms", status_code=302)


@router.get("/support", include_in_schema=False)
def support() -> HTMLResponse:
    html = """
<!doctype html>
<html lang="en">
  <head>
    <meta charset="utf-8" />
    <meta name="viewport" content="width=device-width, initial-scale=1" />
    <title>Sweezy – Support</title>
    <style>
      body { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Arial, sans-serif; margin: 32px; line-height: 1.5; max-width: 860px; }
      a { color: #0b5fff; }
    </style>
  </head>
  <body>
    <h1>Sweezy – Support</h1>
    <p>Email: <a href="mailto:support@sweezy.world">support@sweezy.world</a></p>
  </body>
</html>
"""
    return HTMLResponse(content=html, status_code=200)
