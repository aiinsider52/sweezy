"""Applications: the person's list, sending a CV inside Sweezy, the employer's side, deletion."""
from __future__ import annotations

import json
import logging
import uuid
from datetime import datetime, timedelta, timezone

import pytest
from fastapi.testclient import TestClient

from backend.app.core.database import SessionLocal
from backend.app.core.logging import configure_logging
from backend.app.core.security import create_access_token
from backend.app.main import app
from backend.app.models.chat import NotificationOutbox
from backend.app.models.job import Job, JobApplication, JobApplicationFile
from backend.app.models.notification import NotificationPreference
from backend.app.models.user import User
from backend.app.services import email as email_service
from backend.app.services import job_applications, push_notifications
from backend.app.services.job_sources import base
from backend.app.services.users import UserService

configure_logging()
client = TestClient(app)
MAX = 3 * 1024 * 1024
PDF = b"%PDF-1.7\nCurriculum vitae of Olena Testenko\n%%EOF"
FORM = {
    "candidate_name": "Olena Testenko",
    "contact_email": "olena.private@example.com",
    "candidate_phone": "+41 79 123 45 67",
    "cover_letter": "Guten Tag, ich koche gern.",
    "consent": "true",
    "consent_version": "2026-12",
}


@pytest.fixture(autouse=True)
def switches(monkeypatch):
    monkeypatch.setenv("JOB_IN_APP_APPLY_COUNTRIES", "DE,AT")
    monkeypatch.setattr(push_notifications.get_settings(), "PUSH_NOTIFICATIONS_ENABLED", True)


@pytest.fixture(autouse=True)
def mails(monkeypatch):
    """What would go to the mail service. accept decides whether it takes the message."""
    box = {"sent": [], "accept": True}

    def send(to_email: str, *, subject: str, text_body: str, email_type: str, html_body: str | None = None, images=()) -> bool:
        box["sent"].append({"to": to_email, "subject": subject, "text": text_body, "html": html_body})
        if isinstance(box["accept"], Exception):
            raise box["accept"]
        return box["accept"]

    monkeypatch.setattr(email_service, "_send_email", send)
    return box


def _login(*, verified: bool = True, admin: bool = False) -> tuple[dict[str, str], str]:
    with SessionLocal() as db:
        user = UserService.create(
            db,
            email=f"apply_{uuid.uuid4().hex}@example.com",
            password="StrongPass1!",
            is_superuser=admin,
            role="admin" if admin else "user",
            email_verified=verified,
        )
        token = create_access_token(subject=user.id, is_admin=admin, role=user.role)
        return {"Authorization": f"Bearer {token}"}, user.id


def _job(employer_id: str | None, **values) -> str:
    now = datetime.now(timezone.utc)
    number = uuid.uuid4().hex
    with SessionLocal() as db:
        job = Job(
            **{
                "source": "sweezy",
                "source_job_id": number,
                "canonical_url": f"sweezy://jobs/{number}",
                "apply_url": "sweezy://jobs/apply",
                "title": "Koch",
                "company": "Gasthaus AG",
                "country": "DE",
                "status": "active",
                "employer_id": employer_id,
                "apply_kind": "in_app",
                "last_seen_at": now,
                "posted_at": now,
                **values,
            }
        )
        db.add(job)
        db.commit()
        return job.id


@pytest.fixture
def case():
    """An employer with a vacancy in Germany and somebody who wants it."""

    class Case:
        def __init__(self) -> None:
            self.employer, self.employer_id = _login()
            self.person, self.person_id = _login()
            self.job_id = _job(self.employer_id)

        def apply(self, *, resume: bytes | None = PDF, filename: str = "cv.pdf", job_id: str | None = None, **form):
            parts = {key: (None, value) for key, value in {**FORM, **form}.items() if value is not None}
            if resume is not None:
                parts["resume"] = (filename, resume, "application/pdf")
            return client.post(f"/api/v1/jobs/{job_id or self.job_id}/apply", headers=self.person, files=parts)

        def inbox(self) -> list[dict]:
            response = client.get("/api/v1/jobs/employer/applications", headers=self.employer)
            assert response.status_code == 200, response.text
            return [row for row in response.json() if row["job_id"] == self.job_id]

        def resume(self, headers: dict[str, str] | None = None):
            path = f"/api/v1/jobs/employer/applications/{self.application_id}/resume"
            return client.get(path, headers=headers or self.employer)

        def put(self, status: str, **values):
            body = {"job_id": self.job_id, "status": status, **values}
            return client.put(f"/api/v1/jobs/applications/{self.job_id}", headers=self.person, json=body)

        @property
        def application_id(self) -> str:
            return self.row().id

        def row(self) -> JobApplication:
            with SessionLocal() as db:
                return db.query(JobApplication).filter_by(user_id=self.person_id, job_id=self.job_id).one()

        def files(self) -> int:
            with SessionLocal() as db:
                return db.query(JobApplicationFile).filter_by(user_id=self.person_id).count()

    return Case()


def _code(response) -> str:
    return response.json()["detail"]["code"]


def _change(model, key: str, **values) -> None:
    with SessionLocal() as db:
        row = db.get(model, key)
        for name, value in values.items():
            setattr(row, name, value)
        db.commit()


# ---------------------------------------------------------------- sending


def test_an_application_arrives_with_the_file(case):
    response = case.apply(filename="../../Mein CV.pdf")
    assert response.status_code == 201, response.text
    body = response.json()
    assert (body["status"], body["channel"], body["has_resume"]) == ("applied", "in_app", True)
    assert (body["job_status"], body["apply_kind"]) == ("active", "in_app")
    assert body["applied_at"] and body["employer_opened_at"] is None

    row = case.row()
    assert row.consent_at is not None and row.consent_version == "2026-12"
    [seen] = case.inbox()
    assert (seen["candidate_name"], seen["candidate_phone"]) == ("Olena Testenko", "+41 79 123 45 67")
    assert seen["contact_email"] == seen["candidate_email"] == "olena.private@example.com"
    assert (seen["cover_letter"], seen["has_resume"]) == ("Guten Tag, ich koche gern.", True)

    file = case.resume()
    assert file.status_code == 200 and file.content == PDF
    assert file.headers["Content-Type"] == "application/pdf"
    assert file.headers["Content-Disposition"].startswith("attachment;")
    assert "Mein%20CV.pdf" in file.headers["Content-Disposition"] and ".." not in file.headers["Content-Disposition"]
    assert file.headers["Cache-Control"] == "private, no-store"
    assert file.headers["X-Content-Type-Options"] == "nosniff"


def test_every_refusal_has_its_code(case, monkeypatch):
    assert client.post(f"/api/v1/jobs/{case.job_id}/apply").status_code == 401

    unverified, _ = _login(verified=False)
    signed_in, case.person = case.person, unverified
    response = case.apply()
    assert (response.status_code, _code(response)) == (403, "EMAIL_NOT_VERIFIED")
    case.person = signed_in

    def refused(status: int, code: str, **values) -> None:
        # The limit of five per minute has its own test.
        app.state.limiter._storage.reset()
        answer = case.apply(**values)
        assert (answer.status_code, _code(answer)) == (status, code), values

    refused(404, "job_not_found", job_id="unknown")
    refused(404, "job_not_found", job_id=_job(case.employer_id, status="pending"))
    refused(409, "job_closed", job_id=_job(case.employer_id, status="closed"))
    past = datetime.now(timezone.utc) - timedelta(days=1)
    refused(409, "job_closed", job_id=_job(case.employer_id, expires_at=past))
    refused(409, "apply_outside", job_id=_job(None, source="jooble", apply_kind="website"))
    refused(409, "apply_not_available", job_id=_job(case.employer_id, country="CH"))
    refused(409, "own_job", job_id=_job(case.person_id))
    refused(413, "resume_too_large", resume=b"%PDF-" + b"0" * (MAX - 4))
    refused(413, "resume_too_large", resume=b"%PDF-" + b"0" * (4 * MAX))
    refused(415, "resume_not_pdf", resume=b"PK\x03\x04 a word file")
    refused(415, "resume_not_pdf", resume=b"")
    refused(415, "resume_not_pdf", resume=None)
    for consent in (None, "false", "", "maybe"):
        refused(422, "consent_required", consent=consent)
    for contact in (
        {"candidate_name": "O"},
        {"candidate_name": "x" * 151},
        {"candidate_name": None},
        {"contact_email": "nobody"},
        {"contact_email": "a@b.ch\nBcc: x@y.ch"},
        {"candidate_phone": "call me"},
        {"candidate_phone": "+()-/. "},
        {"candidate_phone": "0" * 41},
    ):
        refused(422, "invalid_contact", **contact)
    refused(422, "letter_too_long", cover_letter="x" * 6001)
    refused(422, "letter_has_gaps", cover_letter="Ruf mich an: [Telefonnummer]")
    assert case.files() == 0
    with SessionLocal() as db:
        assert db.query(JobApplication).filter_by(user_id=case.person_id).count() == 0

    monkeypatch.setenv("JOB_IN_APP_APPLY_COUNTRIES", "")
    refused(409, "apply_not_available")


def test_a_form_that_is_none_is_refused(case):
    path = f"/api/v1/jobs/{case.job_id}/apply"
    response = client.post(path, headers=case.person, json={"consent": True})
    assert response.status_code == 422 and _code(response) == "invalid_form"
    headers = {**case.person, "Content-Type": "multipart/form-data"}
    assert client.post(path, headers=headers, content=b"x").status_code == 422
    # Without a length and without an end: reading stops at the limit.
    headers["Content-Type"] = "multipart/form-data; boundary=b"
    read = 0

    def endless():
        nonlocal read
        yield b'--b\r\nContent-Disposition: form-data; name="resume"; filename="a.pdf"\r\n\r\n%PDF-'
        while read < 200:
            read += 1
            yield b"0" * 100_000

    response = client.post(path, headers=headers, content=endless())
    assert (response.status_code, _code(response)) == (413, "resume_too_large")


def test_exactly_three_megabytes_are_fine(case):
    assert case.apply(resume=b"%PDF-" + b"0" * (MAX - 5)).status_code == 201


def test_only_one_application_per_vacancy(case):
    assert case.apply().status_code == 201
    second = case.apply()
    assert (second.status_code, _code(second)) == (409, "already_applied")
    assert case.files() == 1


def test_a_saved_vacancy_becomes_the_application_and_keeps_the_notes(case):
    assert case.put("saved", notes="nice team").status_code == 200
    response = case.apply()
    assert response.status_code == 201 and response.json()["notes"] == "nice team"
    assert "nice team" not in json.dumps(case.inbox())


def test_five_tries_a_minute_and_ten_applications_a_day(case):
    jobs = [_job(case.employer_id) for _ in range(12)]
    codes = [case.apply(job_id=job_id).status_code for job_id in jobs[:6]]
    assert codes == [201] * 5 + [429]
    from backend.app.core import rate_limit

    assert [rate_limit.allow("10/day", "job-apply", case.person_id) for _ in range(6)] == [True] * 5 + [False]


def test_approve_and_apply_at_once():
    """A vacancy posted in Sweezy can be applied to without waiting for the next sync."""
    employer, employer_id = _login()
    admin, _ = _login(admin=True)
    profile = {
        "company_name": "Gasthaus GmbH",
        "contact_name": "Chef",
        "canton": "DE-BY",
        "contact_email": "unconfirmed@example.com",
        "description": "Ein Gasthaus in Bayern.",
        "country": "DE",
    }
    assert client.put("/api/v1/jobs/employer/profile", headers=employer, json=profile).status_code == 200
    client.post(f"/api/v1/admin/jobs/employers/{employer_id}/verify", headers=admin)
    text = "Wir suchen eine Köchin für unser Team in München. Deutsch mindestens A2."
    body = {"title": "Koch", "description": text, "location": "München", "country": "DE", "canton": "DE-BY"}
    body["employment_type"] = "full"
    created = client.post("/api/v1/jobs/employer/jobs", headers=employer, json=body)
    assert created.status_code == 201, created.text
    job = created.json()
    assert (job["apply_kind"], job["apply_open"], job["german_level"]) == ("in_app", True, "a2")
    assert client.post(f"/api/v1/admin/jobs/{job['id']}/approve", headers=admin).status_code == 200

    person, _ = _login()
    response = client.post(
        f"/api/v1/jobs/{job['id']}/apply", headers=person, data=FORM, files={"resume": ("cv.pdf", PDF, "application/pdf")}
    )
    assert response.status_code == 201, response.text

    body["description"] = "Wir suchen eine Köchin für unser Team. Deutsch mindestens B2. Führerschein Klasse B zwingend."
    edited = client.put(f"/api/v1/jobs/employer/jobs/{job['id']}", headers=employer, json=body)
    assert edited.status_code == 200, edited.text
    assert edited.json()["german_level"] == "b2"
    assert "driving_b" in {row["code"] for row in edited.json()["requirements"]}


# ---------------------------------------------------------------- who may see what


def test_another_company_gets_nothing(case):
    case.apply()
    stranger, _ = _login()
    path = f"/api/v1/jobs/employer/applications/{case.application_id}"
    assert _code(case.resume(stranger)) == "resume_not_found"
    assert case.resume(stranger).status_code == case.resume(case.person).status_code == 404
    for headers in (stranger, case.person):
        assert client.get(path, headers=headers).status_code == 404
        assert client.put(path, headers=headers, json={"status": "offer"}).status_code == 404
        assert case.application_id not in client.get("/api/v1/jobs/employer/applications", headers=headers).text
    assert client.get(path + "/resume").status_code == 401
    assert case.row().employer_opened_at is None


def test_opened_is_only_said_when_it_was_opened(case):
    case.apply()
    before = case.row().updated_at
    case.inbox()
    assert case.row().employer_opened_at is None
    path = f"/api/v1/jobs/employer/applications/{case.application_id}"
    assert client.get(path, headers=case.employer).status_code == 200
    opened = case.row().employer_opened_at
    assert opened is not None and case.row().updated_at == before
    case.resume()
    assert case.row().employer_opened_at == opened
    [mine] = client.get("/api/v1/jobs/applications", headers=case.person).json()
    assert mine["employer_opened_at"] is not None


# ---------------------------------------------------------------- withdrawal and deletion


def test_withdrawing_deletes_everything_at_once(case):
    case.apply()
    assert case.put("withdrawn").status_code == 200
    row = case.row()
    assert case.files() == 0
    assert (row.cover_letter, row.candidate_name, row.candidate_phone, row.contact_email) == (None,) * 4
    assert row.personal_data_deleted_at is not None
    assert row.consent_at is not None  # the proof that there was a consent stays
    assert case.resume().status_code == 404
    [seen] = case.inbox()
    assert seen["status"] == "withdrawn"
    assert (seen["candidate_id"], seen["candidate_email"]) == ("", "")  # 2.4 cannot read null here
    assert not any(seen[key] for key in ("candidate_name", "candidate_phone", "contact_email", "cover_letter", "has_resume"))
    text = json.dumps(case.inbox())
    with SessionLocal() as db:
        account = db.get(User, case.person_id).email
    assert account not in text and "Olena" not in text and case.person_id not in text


def test_an_old_application_of_24_is_hidden_after_the_withdrawal_too(case):
    """2.4 only sets the status, and the employer saw the address of the account."""
    case.put("saved")
    case.put("applied", cover_letter="Hallo")
    [seen] = case.inbox()
    assert seen["candidate_email"].endswith("@example.com") and seen["has_resume"] is False and seen["channel"] is None
    case.put("withdrawn")
    [seen] = case.inbox()
    assert (seen["candidate_id"], seen["candidate_email"], seen["cover_letter"]) == ("", "", None)


def test_after_a_withdrawal_one_can_apply_again(case):
    case.apply()
    case.put("withdrawn")
    response = case.apply(cover_letter="Neuer Versuch")
    assert response.status_code == 201, response.text
    row = case.row()
    assert (row.cover_letter, row.personal_data_deleted_at) == ("Neuer Versuch", None)
    assert case.resume().status_code == 200


def test_removing_it_from_the_list_deletes_the_file(case):
    case.apply()
    assert client.delete(f"/api/v1/jobs/applications/{case.job_id}", headers=case.person).status_code == 204
    assert case.files() == 0 and case.inbox() == []


def test_deleting_the_account_deletes_the_file(case):
    case.apply()
    export = client.get("/api/v1/auth/me/export", headers=case.person)
    assert export.status_code == 200, export.text
    assert "Curriculum vitae" not in export.text and "Olena Testenko" in export.text
    with SessionLocal() as db:
        UserService.delete_account(db, user=db.get(User, case.person_id))
    assert case.files() == 0
    assert case.inbox() == []


def test_the_clean_up_deletes_in_time(case, monkeypatch):
    now = datetime.now(timezone.utc)

    def left(days: int) -> int:
        monkeypatch.setattr(base, "utcnow", lambda: now + timedelta(days=days))
        with SessionLocal() as db:
            job_applications.clean_up(db)
        return case.files()

    case.apply()
    assert left(0) == left(179) == 1
    # Half a year at the most, also while the company is still thinking about it.
    assert left(181) == 0
    assert case.row().candidate_name is None and case.row().status == "applied"

    monkeypatch.setattr(base, "utcnow", lambda: now)
    case.put("withdrawn")
    case.apply()
    path = f"/api/v1/jobs/employer/applications/{case.application_id}"
    assert client.put(path, headers=case.employer, json={"status": "rejected"}).status_code == 200
    assert left(29) == 1
    assert left(31) == 0


def test_without_an_employer_nobody_keeps_the_cv(case, monkeypatch):
    case.apply()
    with SessionLocal() as db:
        UserService.delete_account(db, user=db.get(User, case.employer_id))
        job_applications.clean_up(db)
    assert case.files() == 0


# ---------------------------------------------------------------- the list of the person


def test_a_new_status_keeps_the_letter(case):
    case.put("prepared", cover_letter="Mein Brief", notes="Montag anrufen", next_action_at="2027-01-10T09:00:00Z")
    body = case.put("saved").json()
    assert (body["cover_letter"], body["notes"]) == ("Mein Brief", "Montag anrufen")
    assert body["next_action_at"].startswith("2027-01-10")
    # Only what is sent as null is erased.
    assert case.put("saved", notes=None).json()["notes"] is None
    assert case.row().cover_letter == "Mein Brief"


def test_how_somebody_applied_outside(case):
    case.job_id = _job(None, source="jooble", apply_url="https://ch.jooble.org/desc/1", apply_kind="website")
    case.put("prepared")
    body = case.put("applied", channel="website").json()
    assert (body["channel"], body["apply_kind"], body["has_resume"]) == ("website", "website", False)
    assert case.put("applied", channel="in_app").status_code == 422
    # Their own letter stays with them, even if they withdraw.
    case.put("applied", cover_letter="Mein Brief")
    assert case.put("withdrawn").json()["cover_letter"] == "Mein Brief"


def test_a_sent_letter_stays_as_it_was_sent(case):
    case.apply()
    body = case.put("applied", cover_letter="Etwas anderes", channel="website").json()
    assert (body["cover_letter"], body["channel"]) == ("Guten Tag, ich koche gern.", "in_app")


@pytest.mark.parametrize("status, shown", [("active", "active"), ("expired", "expired"), ("closed", "closed")])
def test_closed_is_only_said_when_it_is_known(case, status, shown):
    case.put("saved")
    _change(Job, case.job_id, status=status)
    [row] = client.get("/api/v1/jobs/applications", headers=case.person).json()
    assert row["job_status"] == shown


def test_who_reports_a_vacancy_as_closed_sees_it_as_closed(case):
    case.put("saved")
    client.post(f"/api/v1/jobs/{case.job_id}/report", headers=case.person, json={"reason": "closed"})
    [row] = client.get("/api/v1/jobs/applications", headers=case.person).json()
    assert row["job_status"] == "closed"
    with SessionLocal() as db:
        assert db.get(Job, case.job_id).status == "active"  # one person alone closes it for nobody else


# ---------------------------------------------------------------- telling the employer


def test_the_notice_goes_to_the_confirmed_address_without_any_personal_data(case, mails, caplog):
    caplog.set_level(logging.DEBUG)
    with SessionLocal() as db:
        db.add(NotificationPreference(user_id=case.employer_id, locale="de", timezone="Europe/Berlin"))
        db.commit()
        account = db.get(User, case.employer_id).email
    case.apply()
    [mail] = mails["sent"]
    assert mail["to"] == account
    assert mail["subject"] == "Neue Bewerbung für «Koch»"
    assert case.row().employer_notified_at is not None
    with SessionLocal() as db:
        [push] = db.query(NotificationOutbox).filter_by(recipient_id=case.employer_id).all()
    assert push.event_type == "job_application_new"
    payload = json.loads(push.payload_json)
    assert payload["aps"]["alert"] == {"title": "Neue Bewerbung", "body": "Für «Koch»"}
    assert (payload["job_id"], payload["application_id"]) == (case.job_id, case.application_id)
    for text in (json.dumps(mail), push.payload_json, caplog.text):
        for secret in ("Olena", "olena.private", "koche gern", "79 123", "Curriculum"):
            assert secret not in text


def test_a_title_cannot_add_lines_to_the_mail(case, mails):
    case.job_id = _job(case.employer_id, title="Koch\r\nBcc: victim@example.com")
    case.apply()
    assert "\n" not in mails["sent"][0]["subject"] and "\r" not in mails["sent"][0]["subject"]


def test_one_mail_per_vacancy_and_hour(case, mails, monkeypatch):
    case.apply()
    first_person = case.person, case.person_id
    case.person, case.person_id = _login()
    case.apply()
    assert len(mails["sent"]) == 1
    assert case.row().employer_notified_at is None  # the truth: nobody told them about this one yet
    now = datetime.now(timezone.utc)
    monkeypatch.setattr(base, "utcnow", lambda: now + timedelta(minutes=61))
    with SessionLocal() as db:
        job_applications.tick(db)
        job_applications.tick(db)
    assert len(mails["sent"]) == 2
    assert case.row().employer_notified_at is not None
    assert first_person[1] != case.person_id


@pytest.mark.parametrize("failure", [email_service.EmailDeliveryError("down"), False])
def test_a_failed_mail_is_tried_again_and_shown_to_the_admin(case, mails, monkeypatch, failure):
    mails["accept"] = failure
    assert case.apply().status_code == 201  # the application is stored either way
    row = case.row()
    assert (row.employer_notified_at, row.notice_attempts) == (None, 1)

    admin, _ = _login(admin=True)
    listed = client.get("/api/v1/admin/jobs/notices", headers=admin)
    assert listed.status_code == 200, listed.text
    entry = next(item for item in listed.json() if item["application_id"] == case.application_id)
    assert (entry["attempts"], entry["job_title"]) == (1, "Koch")
    assert "Olena" not in listed.text and "olena" not in listed.text
    assert client.get("/api/v1/admin/jobs/notices", headers=case.person).status_code == 403

    now = datetime.now(timezone.utc)

    def later(minutes: int) -> int:
        monkeypatch.setattr(base, "utcnow", lambda: now + timedelta(minutes=minutes))
        with SessionLocal() as db:
            job_applications.send_notices(db, case.job_id)
        return case.row().notice_attempts

    assert later(1) == 1
    assert later(6) == 2
    assert later(10) == 2  # the pauses get longer
    mails["accept"] = True
    assert later(20) == 3
    assert case.row().employer_notified_at is not None
    assert later(500) == 3
    assert case.application_id not in client.get("/api/v1/admin/jobs/notices", headers=admin).text


def test_an_unconfirmed_employer_gets_no_mail(case, mails):
    _change(User, case.employer_id, email_verified=False)
    case.apply()
    assert mails["sent"] == [] and case.row().employer_notified_at is None


def test_the_answer_of_the_company_comes_in_the_language_of_the_person(case):
    case.apply()
    with SessionLocal() as db:
        db.add(NotificationPreference(user_id=case.person_id, locale="en", timezone="Europe/Berlin"))
        db.commit()
    path = f"/api/v1/jobs/employer/applications/{case.application_id}"
    for _ in range(2):
        response = client.put(path, headers=case.employer, json={"status": "interview", "notes": "Monday"})
        assert response.status_code == 200, response.text
    with SessionLocal() as db:
        [push] = db.query(NotificationOutbox).filter_by(recipient_id=case.person_id).all()
    alert = json.loads(push.payload_json)["aps"]["alert"]
    assert alert == {"title": "Invitation to an interview", "body": "Gasthaus AG invites you to an interview."}
    assert client.put(path, headers=case.employer, json={"status": "applied"}).status_code in {409, 422}


def test_the_mail_service_says_whether_it_took_the_message(monkeypatch):
    monkeypatch.undo()
    settings = email_service.get_settings()
    monkeypatch.setattr(settings, "RESEND_API_KEY", None)
    assert email_service.send_new_application_email("a@example.com", "Koch", "uk") is False
