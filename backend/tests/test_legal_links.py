from __future__ import annotations

from fastapi.testclient import TestClient
import pytest

from backend.app.main import app


@pytest.mark.parametrize("page", ["privacy", "terms"])
def test_old_legal_links_open_the_text_on_the_website(page: str) -> None:
    response = TestClient(app).get(f"/legal/{page}", follow_redirects=False)
    assert response.status_code == 302
    assert response.headers["location"] == f"https://www.sweezy.world/{page}"
