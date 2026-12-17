"""Token expiry and refresh, rate limits, CORS, CSV export and budgets."""
import csv
import io
import time
import uuid

from fastapi.testclient import TestClient
from jose import jwt

from app import main
from app.main import app

client = TestClient(app)


def _login(name="Sec Tester"):
    email = f"sec_{uuid.uuid4().hex[:8]}@example.com"
    client.post("/users/", json={"email": email, "password": "pw", "full_name": name})
    token = client.post("/token", data={"username": email, "password": "pw"}).json()["access_token"]
    me = client.get("/users/me", headers={"Authorization": f"Bearer {token}"}).json()
    return {"Authorization": f"Bearer {token}"}, me


def _bearer(claims):
    return {"Authorization": "Bearer " + jwt.encode(claims, main.SECRET_KEY, algorithm=main.ALGORITHM)}


def _rows(r):
    assert r.status_code == 200, r.text
    assert r.headers["content-type"].startswith("text/csv")
    return list(csv.reader(io.StringIO(r.content.decode("utf-8-sig"))))


def test_expired_and_legacy_tokens():
    _, me = _login()
    email = me["email"]
    assert client.get("/users/me", headers=_bearer({"sub": email, "exp": int(time.time()) - 10})).status_code == 401
    assert client.post("/token/refresh", headers=_bearer({"sub": email, "exp": int(time.time()) - 10})).status_code == 401

    legacy = _bearer({"sub": email})  # logins from before tokens expired: no "exp"; still work, for now
    assert client.get("/users/me", headers=legacy).status_code == 200
    r = client.post("/token/refresh", headers=legacy)
    assert r.status_code == 200 and "exp" in jwt.get_unverified_claims(r.json()["access_token"])
    fresh = {"Authorization": "Bearer " + r.json()["access_token"]}
    assert client.get("/users/me", headers=fresh).json()["email"] == email


def test_wrong_passwords_lock_the_email_for_a_while():
    _, me = _login()
    bad = {"username": me["email"], "password": "nope"}
    assert [client.post("/token", data=bad).status_code for _ in range(5)] == [401] * 5
    r = client.post("/token", data={"username": me["email"], "password": "pw"})  # even the right one, for now
    assert r.status_code == 429 and int(r.headers["Retry-After"]) > 0
    other, _ = _login()  # other emails are not affected
    assert other


def test_rate_limit_window(monkeypatch):
    now = [1000.0]
    monkeypatch.setattr(main.time, "monotonic", lambda: now[0])
    key = f"t:{uuid.uuid4().hex}"
    main._rate_limit(key, 2, 60)
    main._rate_limit(key, 2, 60)
    try:
        main._rate_limit(key, 2, 60)
        raise AssertionError("third hit allowed")
    except main.HTTPException as e:
        assert e.status_code == 429
    now[0] += 61  # the window moved on
    main._rate_limit(key, 2, 60)


def test_cors_allows_configured_and_local_origins_only():
    def allowed(origin):
        r = client.options("/expenses/", headers={"Origin": origin, "Access-Control-Request-Method": "GET"})
        return r.headers.get("access-control-allow-origin") == origin

    assert allowed("http://localhost:5173")
    assert allowed("http://127.0.0.1:8080")
    assert not allowed("https://evil.example")
    assert not allowed("http://localhost.evil.example")


def test_export_my_expenses_as_csv():
    h, _ = _login()
    for date, note in [("2026-12-02T09:00:00", "=HYPERLINK(\"x\")"), ("2026-11-30T09:00:00", "chai ₹ 🔁")]:
        body = {"date": date, "category": "Food", "amount": 12.5, "description": note, "payment_method": "UPI",
                "tags": ["a", "b"]}
        client.post("/expenses/", headers=h, json=body)
    rows = _rows(client.get("/expenses/export", headers=h))
    assert rows == [
        ["Date", "Category", "Amount", "Description", "Payment method", "Tags"],
        ["2026-11-30", "Food", "12.50", "chai ₹ 🔁", "UPI", "a b"],  # oldest first
        ["2026-12-02", "Food", "12.50", "'=HYPERLINK(\"x\")", "UPI", "a b"],  # can't run as a formula
    ]
    assert client.get("/expenses/export").status_code == 401


def test_export_group_with_shares():
    payer, payer_me = _login("Asha")
    friend, friend_me = _login("Ravi")
    outsider, _ = _login()
    gid = client.post("/groups/", json={"name": "Flat"}, headers=payer).json()["id"]
    client.post(f"/groups/{gid}/join", headers=friend)
    client.post(f"/groups/{gid}/expenses", headers=payer,
                json={"date": "2026-12-01T10:00:00", "category": "Bills", "amount": 90, "description": "wifi"})
    rows = _rows(client.get(f"/groups/{gid}/export", headers=friend))
    assert rows == [
        ["Date", "Category", "Description", "Amount", "Paid by", "Asha share", "Ravi share"],
        ["2026-12-01", "Bills", "wifi", "90.00", "Asha", "45.00", "45.00"],
    ]
    assert client.get(f"/groups/{gid}/export", headers=outsider).status_code == 403


def test_budgets_replace_and_validate():
    h, _ = _login()
    assert client.get("/budgets", headers=h).json() == {}
    r = client.put("/budgets", headers=h, json={"Food": 5000, "Bills.Rent $": 12000.5})
    assert r.status_code == 200, r.text
    assert client.get("/budgets", headers=h).json() == {"Food": 5000, "Bills.Rent $": 12000.5}
    client.put("/budgets", headers=h, json={"Food": 4000})  # replaces: Bills is gone
    assert client.get("/budgets", headers=h).json() == {"Food": 4000}
    assert client.put("/budgets", headers=h, json={"Food": 0}).status_code == 422
    assert client.put("/budgets", headers=h, json={"": 10}).status_code == 422
    assert client.put("/budgets", headers=h, json={f"c{i}": 1 for i in range(51)}).status_code == 422
    other, _ = _login()
    assert client.get("/budgets", headers=other).json() == {}  # each user's own
