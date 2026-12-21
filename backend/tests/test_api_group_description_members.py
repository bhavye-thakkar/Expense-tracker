"""Group descriptions, and removing someone from a group (or leaving it)."""
import uuid

from fastapi.testclient import TestClient

from app.main import app

client = TestClient(app)


def _login(name):
    email = f"grp_{uuid.uuid4().hex[:8]}@example.com"
    client.post("/users/", json={"email": email, "password": "pw", "full_name": name})
    token = client.post("/token", data={"username": email, "password": "pw"}).json()["access_token"]
    h = {"Authorization": f"Bearer {token}"}
    return h, client.get("/users/me", headers=h).json()["id"]


def test_description_on_create_edit_and_clear():
    h, _ = _login("Maker")
    g = client.post("/groups/", json={"name": "Flat", "description": "  4B, rent and bills "}, headers=h).json()
    assert g["description"] == "4B, rent and bills"
    assert client.patch(f"/groups/{g['id']}", json={"description": "Goa trip"}, headers=h).json()["description"] == "Goa trip"
    kept = client.patch(f"/groups/{g['id']}", json={"name": "Flat 4B"}, headers=h).json()  # left out: kept
    assert (kept["name"], kept["description"]) == ("Flat 4B", "Goa trip")
    assert client.patch(f"/groups/{g['id']}", json={"description": ""}, headers=h).json()["description"] is None
    assert client.patch(f"/groups/{g['id']}", json={"description": "x" * 301}, headers=h).status_code == 422
    assert client.post("/groups/", json={"name": "Old style"}, headers=h).json()["description"] is None


def test_remove_member_and_leave():
    maker, maker_id = _login("Asha")
    ravi, ravi_id = _login("Ravi")
    meera, meera_id = _login("Meera")
    gid = client.post("/groups/", json={"name": "Trip"}, headers=maker).json()["id"]
    client.post(f"/groups/{gid}/join", headers=ravi)
    client.post(f"/groups/{gid}/join", headers=meera)
    client.post(f"/groups/{gid}/expenses", headers=maker,
                json={"date": "2026-12-01T10:00:00", "category": "Food", "amount": 90, "description": "dinner"})

    r = client.delete(f"/groups/{gid}/members/{ravi_id}", headers=maker)
    assert r.status_code == 400 and r.json()["detail"] == "Settle up first: Ravi owes 30.00"
    r = client.delete(f"/groups/{gid}/members/{ravi_id}", headers=ravi)
    assert r.json()["detail"] == "Settle up first: You owe 30.00"
    assert client.delete(f"/groups/{gid}/members/{ravi_id}", headers=meera).status_code == 403  # not the maker
    assert client.delete(f"/groups/{gid}/members/{maker_id}", headers=maker).status_code == 400  # maker can't leave

    # settled (the dinner is gone): out they go, the maker removing one and the other leaving
    eid = client.get(f"/groups/{gid}/expenses/", headers=maker).json()[0]["id"]
    client.delete(f"/groups/{gid}/expenses/{eid}", headers=maker)
    assert client.delete(f"/groups/{gid}/members/{ravi_id}", headers=maker).json()["message"] == "Removed from the group"
    assert client.delete(f"/groups/{gid}/members/{meera_id}", headers=meera).json()["message"] == "Left the group"
    assert [m["id"] for m in client.get(f"/groups/{gid}/members/", headers=maker).json()] == [maker_id]
    assert client.get(f"/groups/{gid}/expenses/", headers=ravi).status_code == 403  # no longer in it
    assert client.delete(f"/groups/{gid}/members/{ravi_id}", headers=maker).status_code == 404
