"""PUT /expenses/{id} and PUT /groups/{group_id}/expenses/{id}."""
import uuid

from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)
EXPENSE = {"date": "2026-12-01T10:00:00", "category": "Food", "amount": 100.0,
           "description": "lunch", "payment_method": "UPI", "tags": ["work"]}


def _login():
    email = f"edit_{uuid.uuid4().hex[:8]}@example.com"
    client.post("/users/", json={"email": email, "password": "pw", "full_name": "Edit Tester"})
    token = client.post("/token", data={"username": email, "password": "pw"}).json()["access_token"]
    me = client.get("/users/me", headers={"Authorization": f"Bearer {token}"}).json()
    return {"Authorization": f"Bearer {token}"}, me


def test_update_own_expense():
    h, _ = _login()
    eid = client.post("/expenses/", json=EXPENSE, headers=h).json()["id"]
    r = client.put(f"/expenses/{eid}", json={**EXPENSE, "amount": 250.5, "category": "Bills", "tags": []}, headers=h)
    assert r.status_code == 200, r.text
    assert (r.json()["amount"], r.json()["category"], r.json()["tags"], r.json()["id"]) == (250.5, "Bills", [], eid)
    assert [e["amount"] for e in client.get("/expenses/", headers=h).json()] == [250.5]


def test_update_someone_elses_or_missing_expense_is_404():
    owner, _ = _login()
    other, _ = _login()
    eid = client.post("/expenses/", json=EXPENSE, headers=owner).json()["id"]
    assert client.put(f"/expenses/{eid}", json=EXPENSE, headers=other).status_code == 404
    assert client.put("/expenses/999999", json=EXPENSE, headers=owner).status_code == 404
    assert client.put(f"/expenses/{eid}", json={**EXPENSE, "payment_method": " "}, headers=owner).status_code == 422


def test_update_group_expense_resplits_and_checks_rights():
    payer, _ = _login()
    friend, friend_me = _login()
    gid = client.post("/groups/", json={"name": "Trip"}, headers=payer).json()["id"]
    client.post(f"/groups/{gid}/join", headers=friend)
    body = {"date": "2026-12-01T10:00:00", "category": "Food", "amount": 100.0, "description": "dinner"}
    eid = client.post(f"/groups/{gid}/expenses", json=body, headers=payer).json()["id"]

    # the friend neither paid nor made the group
    assert client.put(f"/groups/{gid}/expenses/{eid}", json=body, headers=friend).status_code == 403

    custom = {**body, "amount": 300.0, "split_type": "custom", "custom_splits": {str(friend_me["id"]): 100}}
    r = client.put(f"/groups/{gid}/expenses/{eid}", json=custom, headers=payer)
    assert r.status_code == 200, r.text
    assert [(s["user_id"], s["amount"]) for s in r.json()["splits"]] == [(friend_me["id"], 300.0)]
    summary = {m["id"]: m["balance"] for m in client.get(f"/groups/{gid}/summary", headers=payer).json()}
    assert summary[friend_me["id"]] == -300.0  # owes the whole edited amount

    assert client.put(f"/groups/{gid}/expenses/999999", json=body, headers=payer).status_code == 404
    bad = {**custom, "custom_splits": {str(friend_me["id"]): 40}}
    assert client.put(f"/groups/{gid}/expenses/{eid}", json=bad, headers=payer).status_code == 400
