"""Settle up: marking shares paid back, squaring up with someone, and what that does to balances."""
import uuid

from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)


def _login(name):
    email = f"settle_{uuid.uuid4().hex[:8]}@example.com"
    client.post("/users/", json={"email": email, "password": "pw", "full_name": name})
    token = client.post("/token", data={"username": email, "password": "pw"}).json()["access_token"]
    h = {"Authorization": f"Bearer {token}"}
    return h, client.get("/users/me", headers=h).json()["id"]


def _setup():
    """Asha paid 1200 (dinner), Ravi paid 400 (cab), split three ways with Meera."""
    (asha, a), (ravi, r), (meera, m) = _login("Asha"), _login("Ravi"), _login("Meera")
    gid = client.post("/groups/", json={"name": "Trip"}, headers=asha).json()["id"]
    client.post(f"/groups/{gid}/join", headers=ravi)
    client.post(f"/groups/{gid}/join", headers=meera)
    dinner = client.post(f"/groups/{gid}/expenses", headers=asha, json={
        "date": "2026-12-01T20:00:00", "category": "Food", "amount": 1200, "description": "Dinner"}).json()["id"]
    cab = client.post(f"/groups/{gid}/expenses", headers=ravi, json={
        "date": "2026-12-02T09:00:00", "category": "Transportation", "amount": 400, "description": "Cab"}).json()["id"]
    return gid, dinner, cab, (asha, a), (ravi, r), (meera, m)


def _balances(gid, h):
    return {row["full_name"]: row["balance"] for row in client.get(f"/groups/{gid}/summary", headers=h).json()}


def test_marking_a_share_paid_moves_balances():
    gid, dinner, _, (asha, _a), (ravi, r), (meera, m) = _setup()
    # each share is 400 + 133.33 = 533.33
    assert _balances(gid, asha) == {"Asha": 666.67, "Ravi": -133.33, "Meera": -533.33}

    url = f"/groups/{gid}/expenses/{dinner}/splits/{m}"
    assert client.put(url, json={"paid": True}, headers=ravi).status_code == 403  # not in it, not the maker
    assert client.put(url, json={"paid": True}, headers=meera).json() == {"paid": True}
    assert _balances(gid, asha) == {"Asha": 266.67, "Ravi": -133.33, "Meera": -133.33}  # Meera paid Asha 400
    split = next(s for s in client.get(f"/groups/{gid}/expenses/", headers=asha).json()[0]["splits"] if s["user_id"] == m)
    assert split["paid"] is True

    assert client.put(url, json={"paid": False}, headers=asha).status_code == 200  # undo, by the payer
    assert _balances(gid, asha)["Meera"] == -533.33
    payer_split = f"/groups/{gid}/expenses/{dinner}/splits/{_a}"
    assert client.put(payer_split, json={"paid": True}, headers=asha).status_code == 400  # payer owes nothing
    assert client.put(f"/groups/{gid}/expenses/{dinner}/splits/999999", json={"paid": True},
                      headers=asha).status_code == 404


def test_settle_up_squares_both_ways_between_two_people_only():
    gid, dinner, cab, (asha, a), (ravi, r), (meera, m) = _setup()
    # between Asha and Ravi: Ravi owes 400 for dinner, Asha owes 133.33 for the cab
    assert client.post(f"/groups/{gid}/settle", json={"with_user_id": r}, headers=asha).json() == {"settled": 2}
    b = _balances(gid, asha)
    assert b == {"Asha": 400.0, "Ravi": 133.33, "Meera": -533.33}  # Meera still owes them both
    assert round(sum(b.values()), 2) == 0
    assert client.post(f"/groups/{gid}/settle", json={"with_user_id": r}, headers=asha).json() == {"settled": 0}
    assert client.post(f"/groups/{gid}/settle", json={"with_user_id": a}, headers=asha).status_code == 400

    # everyone squares up with everyone: all settled, so anyone can now leave
    client.post(f"/groups/{gid}/settle", json={"with_user_id": a}, headers=meera)
    client.post(f"/groups/{gid}/settle", json={"with_user_id": r}, headers=meera)
    assert set(_balances(gid, asha).values()) == {0.0}
    assert client.delete(f"/groups/{gid}/members/{m}", headers=meera).status_code == 200


def test_editing_keeps_paid_only_when_the_share_is_the_same():
    gid, dinner, _, (asha, _a), (ravi, r), (meera, m) = _setup()
    client.post(f"/groups/{gid}/settle", json={"with_user_id": m}, headers=asha)  # Meera paid her 400

    def paid_by_user(amount, note):
        e = client.put(f"/groups/{gid}/expenses/{dinner}", headers=asha, json={
            "date": "2026-12-01T20:00:00", "category": "Food", "amount": amount, "description": note}).json()
        return {s["user_id"]: s["paid"] for s in e["splits"]}

    assert paid_by_user(1200, "Dinner at the shack")[m] is True  # only the note changed
    assert paid_by_user(1500, "Dinner and dessert")[m] is False  # her share is 500 now: owed again
