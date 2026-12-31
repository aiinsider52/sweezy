from typing import List

from fastapi import APIRouter, HTTPException, Query, Request

from ..dependencies import CurrentAdmin, DBSession, OptionalAdmin
from ..schemas import GuideCreate, GuideOut, GuideUpdate
from ..services import GuideService
from ..core.countries import normalize_country_code
from ..core.http_cache import CacheableRoute


router = APIRouter(route_class=CacheableRoute)


@router.get("", response_model=List[GuideOut], include_in_schema=False)
@router.get("/", response_model=List[GuideOut])
def list_guides(
    db: DBSession,
    is_admin: OptionalAdmin,
    offset: int = Query(0, ge=0),
    limit: int = Query(100, ge=1, le=1000),
    status: str | None = None,
    include_drafts: bool = False,
    country_code: str = Query("CH", min_length=2, max_length=2),
    language: str | None = Query(None, min_length=2, max_length=10),
) -> list[GuideOut]:
    if (include_drafts or (status and status != "published")) and not is_admin:
        raise HTTPException(status_code=403, detail="Admin access required")
    try:
        country_code = normalize_country_code(country_code)
    except ValueError as exc:
        raise HTTPException(status_code=422, detail=str(exc)) from exc
    return GuideService.list(
        db, offset=offset, limit=limit, status=status, include_drafts=include_drafts,
        country_code=country_code, language=language,
    )


@router.get("/{guide_id}", response_model=GuideOut)
def get_guide(guide_id: str, db: DBSession, is_admin: OptionalAdmin) -> GuideOut:
    obj = GuideService.get(db, guide_id)
    if not obj or ((obj.status != "published" or not obj.is_published) and not is_admin):
        raise HTTPException(status_code=404, detail="Guide not found")
    return obj


@router.get("/slug/{slug}", response_model=GuideOut)
def get_guide_by_slug(slug: str, db: DBSession, is_admin: OptionalAdmin) -> GuideOut:
    obj = GuideService.get_by_slug(db, slug)
    if not obj or ((obj.status != "published" or not obj.is_published) and not is_admin):
        raise HTTPException(status_code=404, detail="Guide not found")
    return obj


@router.post("", response_model=GuideOut, include_in_schema=False)
@router.post("/", response_model=GuideOut)
def create_guide(payload: GuideCreate, db: DBSession, req: Request, _: CurrentAdmin) -> GuideOut:
    try:
        obj = GuideService.create(db, payload)
    except ValueError as exc:
        raise HTTPException(status_code=422, detail=str(exc)) from exc
    try:
        from ..services.audit import log_audit
        user_email = req.headers.get("x-user-email") or "admin"
        log_audit(db, user_email=user_email, action="create", entity="guides", entity_id=obj.id, before=None, after=obj)
    except Exception:
        pass
    return obj


@router.put("/{guide_id}", response_model=GuideOut)
def update_guide(guide_id: str, payload: GuideUpdate, db: DBSession, req: Request, _: CurrentAdmin) -> GuideOut:
    obj = GuideService.get(db, guide_id)
    if not obj:
        raise HTTPException(status_code=404, detail="Guide not found")
    before = obj
    try:
        obj = GuideService.update(db, obj, payload)
    except ValueError as exc:
        raise HTTPException(status_code=422, detail=str(exc)) from exc
    try:
        from ..services.audit import log_audit
        user_email = req.headers.get("x-user-email") or "admin"
        log_audit(db, user_email=user_email, action="update", entity="guides", entity_id=obj.id, before=before, after=obj)
    except Exception:
        pass
    return obj


@router.delete("/{guide_id}", status_code=204)
def delete_guide(guide_id: str, db: DBSession, req: Request, _: CurrentAdmin) -> None:
    obj = GuideService.get(db, guide_id)
    if not obj:
        raise HTTPException(status_code=404, detail="Guide not found")
    before = obj
    GuideService.delete(db, obj)
    try:
        from ..services.audit import log_audit
        user_email = req.headers.get("x-user-email") or "admin"
        log_audit(db, user_email=user_email, action="delete", entity="guides", entity_id=guide_id, before=before, after=None)
    except Exception:
        pass
    return None
