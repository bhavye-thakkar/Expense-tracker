"""The app runs on Indian time while the server's clock is UTC."""
import uuid
from datetime import datetime, timedelta, timezone

from fastapi.testclient import TestClient

from app import clock, crud
from app.crud import Doc
from app.database import db
from app.main import app

client = TestClient(app)


class _LateNight(datetime):
    """The server's clock at 20:00 UTC on 31 Dec: 01:30 on 1 Jan in India."""
    @classmethod
    def now(cls, tz=None):
        t = datetime(2026, 12, 31, 20, 0, tzinfo=timezone.utc)
        return t.astimezone(tz) if tz else t.replace(tzinfo=None)


def test_today_is_the_indian_day(monkeypatch):
    monkeypatch.setattr(clock, "datetime", _LateNight)
    assert clock.now_ist() == datetime(2027, 1, 1, 1, 30)
    text = crud.spending_summary(db, Doc(id=-1, full_name="Asha"))
    assert "Today: 2027-01-01" in text and "this month (Jan 2027)" in text


def test_dates_are_kept_in_indian_time():
    email = f"ist_{uuid.uuid4().hex[:8]}@example.com"
    client.post("/users/", json={"email": email, "password": "pw", "full_name": "Asha"})
    token = client.post("/token", data={"username": email, "password": "pw"}).json()["access_token"]
    h = {"Authorization": f"Bearer {token}"}

    def saved(date):
        return client.post("/expenses/", headers=h, json={"date": date, "category": "Food", "amount": 1,
                                                          "payment_method": "UPI"}).json()["date"]
    assert saved("2026-12-22T09:15:00") == "2026-12-22T09:15:00"  # what the app sends: already Indian time
    assert saved("2026-12-22T20:00:00Z") == "2026-12-23T01:30:00"  # past midnight in India

    made = datetime.fromisoformat(client.post("/groups/", headers=h, json={"name": "Flat"}).json()["created_at"])
    india = datetime.now(timezone(timedelta(hours=5, minutes=30))).replace(tzinfo=None)
    assert abs((india - made).total_seconds()) < 60
