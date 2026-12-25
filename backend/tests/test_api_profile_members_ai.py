"""Profile, group members/summary and AI endpoints. The Gemini network call is always mocked."""
import uuid
from datetime import datetime, timezone

import pytest
import requests
from fastapi.testclient import TestClient

from app import gemini
from app.main import app

client = TestClient(app)


def new_user(name="Test User"):
    """Register a fresh user; return (auth headers, email)."""
    email = f"pma_{uuid.uuid4().hex[:12]}@example.com"
    r = client.post("/users/", json={"email": email, "password": "pw123456", "full_name": name})
    assert r.status_code == 200, r.text
    r = client.post("/token", data={"username": email, "password": "pw123456"})
    assert r.status_code == 200, r.text
    return {"Authorization": f"Bearer {r.json()['access_token']}"}, email


def new_group(headers):
    r = client.post("/groups/", json={"name": "Trip"}, headers=headers)
    assert r.status_code == 200, r.text
    return r.json()["id"]


class FakeResp:
    def __init__(self, data, status_code=200):
        self.data, self.status_code, self.text = data, status_code, str(data)
        self.ok = status_code < 400

    def json(self):
        return self.data


@pytest.fixture
def captured(monkeypatch):
    """Patch requests.post; set `captured["response"]` to control what it returns."""
    calls = {"response": FakeResp({})}

    def fake_post(url, json=None, headers=None, timeout=None):
        calls.update(url=url, json=json, headers=headers, timeout=timeout)
        if isinstance(calls["response"], Exception):
            raise calls["response"]
        return calls["response"]

    monkeypatch.setattr(gemini.requests, "post", fake_post)
    monkeypatch.setenv("GEMINI_API_KEY", "test-key")
    monkeypatch.delenv("GEMINI_MODEL", raising=False)
    monkeypatch.delenv("GEMINI_DECISION_MODEL", raising=False)
    return calls


# ---------- /users/me ----------

def test_get_me():
    headers, email = new_user("Asha Rao")
    r = client.get("/users/me", headers=headers)
    assert r.status_code == 200
    body = r.json()
    assert body == {"id": body["id"], "email": email, "full_name": "Asha Rao", "code": body["code"]}
    assert len(body["code"]) == 6 and body["code"].isdigit()


def test_me_requires_auth():
    assert client.get("/users/me").status_code == 401
    assert client.patch("/users/me", json={"full_name": "X"}).status_code == 401


def test_patch_me_updates_name():
    headers, email = new_user("Old Name")
    r = client.patch("/users/me", json={"full_name": "  New Name "}, headers=headers)
    assert r.status_code == 200
    assert r.json()["full_name"] == "New Name"
    assert r.json()["email"] == email
    assert client.get("/users/me", headers=headers).json()["full_name"] == "New Name"


@pytest.mark.parametrize("body", [{"full_name": ""}, {"full_name": "   "}, {}])
def test_patch_me_rejects_empty_name(body):
    headers, _ = new_user()
    assert client.patch("/users/me", json=body, headers=headers).status_code == 422


# ---------- POST /groups/{id}/members ----------

def test_add_member_success_and_duplicate():
    a, _ = new_user("A")
    _, b_email = new_user("B")
    gid = new_group(a)

    r = client.post(f"/groups/{gid}/members", json={"email": b_email}, headers=a)
    assert r.status_code == 200, r.text
    assert r.json()["email"] == b_email and r.json()["full_name"] == "B"
    assert set(r.json()) == {"id", "full_name", "email"}

    members = client.get(f"/groups/{gid}/members/", headers=a).json()
    assert b_email in [m["email"] for m in members]

    r = client.post(f"/groups/{gid}/members", json={"email": b_email}, headers=a)
    assert r.status_code == 400


def test_add_member_errors():
    a, _ = new_user()
    outsider, _ = new_user()
    _, c_email = new_user()
    gid = new_group(a)

    assert client.post(f"/groups/{gid}/members", json={"email": c_email}, headers=outsider).status_code == 403
    assert client.post(f"/groups/{gid}/members", json={"email": "nobody_x@example.com"},
                       headers=a).status_code == 404
    assert client.post("/groups/999999/members", json={"email": c_email}, headers=a).status_code == 404
    assert client.post(f"/groups/{gid}/members", json={"email": c_email}).status_code == 401


# ---------- GET /groups/{id}/summary ----------

def test_group_summary_math():
    a, a_email = new_user("A")
    b, b_email = new_user("B")
    gid = new_group(a)
    assert client.post(f"/groups/{gid}/members", json={"email": b_email}, headers=a).status_code == 200

    r = client.post(f"/groups/{gid}/expenses", headers=a, json={
        "date": datetime.now(timezone.utc).isoformat(), "category": "Food",
        "amount": 100, "description": "Dinner", "split_type": "equal",
    })
    assert r.status_code == 200, r.text

    r = client.get(f"/groups/{gid}/summary", headers=b)
    assert r.status_code == 200
    rows = {row["email"]: row for row in r.json()}
    assert rows[a_email]["paid"] == 100 and rows[a_email]["share"] == 50 and rows[a_email]["balance"] == 50
    assert rows[b_email]["paid"] == 0 and rows[b_email]["share"] == 50 and rows[b_email]["balance"] == -50
    assert set(rows[a_email]) == {"id", "full_name", "email", "paid", "share", "balance"}


def test_group_summary_errors():
    a, _ = new_user()
    outsider, _ = new_user()
    gid = new_group(a)
    assert client.get(f"/groups/{gid}/summary", headers=outsider).status_code == 403
    assert client.get("/groups/999999/summary", headers=a).status_code == 404
    assert client.get(f"/groups/{gid}/summary").status_code == 401
    # empty group: just the creator, all zeros
    assert [(r["paid"], r["share"], r["balance"]) for r in
            client.get(f"/groups/{gid}/summary", headers=a).json()] == [(0, 0, 0)]


# ---------- POST /ai/categorize ----------

@pytest.mark.parametrize("text,expected", [
    ("Rs 250 spent at SWIGGY", "Food"),
    ("Rs.250 debited to VPA swiggy@icici", "Food"),
    ("Uber trip", "Transportation"),
    ("Petrol at HPCL", "Transportation"),
    ("Amazon Prime Video", "Entertainment"),
    ("Airtel recharge", "Bills"),
    ("Apollo Pharmacy", "Health"),
    ("Coursera course", "Education"),
    ("Flipkart order", "Shopping"),
    ("UPI to ravi@okaxis", "Others"),
    ("Coca cola", "Others"),
    ("youtube video", "Others"),
])
def test_rule_category(text, expected):
    assert gemini.rule_category(text)[0] == expected


def test_categorize_no_key_uses_rules(monkeypatch):
    monkeypatch.delenv("GEMINI_API_KEY", raising=False)
    monkeypatch.setattr(gemini.requests, "post", lambda *a, **k: pytest.fail("network called"))
    headers, _ = new_user()
    r = client.post("/ai/categorize", headers=headers, json={"items": [
        {"id": "a", "text": "Rs 250 spent at SWIGGY"}, {"id": "b", "text": "ATM withdrawal"},
    ]})
    assert r.status_code == 200, r.text
    res = r.json()["results"]
    assert res["a"]["category"] == "Food" and res["a"]["source"] == "rules"
    assert res["b"]["category"] == "Others" and res["b"]["source"] == "rules"
    assert isinstance(res["a"]["confidence"], float)


def test_categorize_with_gemini(captured):
    captured["response"] = FakeResp({"answers": {
        "t0": {"type": "choice", "choice": "food", "confidence": 0.93, "probabilities": {"food": 0.93}},
        "t1": {"type": "choice", "choice": "shopping", "confidence": 0.3},
        "t2": {"type": "choice", "choice": "other", "confidence": 0.8},
    }})
    headers, _ = new_user()
    r = client.post("/ai/categorize", headers=headers, json={"items": [
        {"id": "x1", "text": "Paid Rs 180 to\nZOMATO"},
        {"id": "x2", "text": "Netflix monthly"},
        {"id": "x3", "text": "Sent to Mom"},
    ]})
    assert r.status_code == 200, r.text
    res = r.json()["results"]
    assert res["x1"] == {"category": "Food", "confidence": 0.93, "source": "gemini"}
    assert res["x2"]["source"] == "rules" and res["x2"]["category"] == "Entertainment"  # low confidence
    assert res["x3"] == {"category": "Others", "confidence": 0.8, "source": "gemini"}

    assert captured["url"] == "https://generativelanguage.googleapis.com/v1beta/decisions"
    assert captured["headers"]["x-goog-api-key"] == "test-key"
    assert captured["timeout"] == 30
    body = captured["json"]
    assert body["model"] == "gemini-decision-1"
    assert body["input"] == "#0: Paid Rs 180 to ZOMATO\n#1: Netflix monthly\n#2: Sent to Mom"
    assert set(body["questions"]) == {"t0", "t1", "t2"}
    q = body["questions"]["t1"]
    assert q["type"] == "choice" and "#1" in q["instructions"]
    assert set(q["criteria"]) == {"food", "transportation", "shopping", "entertainment",
                                  "bills", "health", "education", "other"}


@pytest.mark.parametrize("response", [
    requests.ConnectionError("down"),
    FakeResp({"error": {"message": "quota"}}, 429),
    FakeResp(["not", "a", "dict"]),
    FakeResp({"answers": "garbage"}),
])
def test_categorize_gemini_failure_falls_back(captured, response):
    captured["response"] = response
    headers, _ = new_user()
    r = client.post("/ai/categorize", headers=headers, json={"items": [{"id": "1", "text": "Ola ride"}]})
    assert r.status_code == 200, r.text
    assert r.json()["results"]["1"]["category"] == "Transportation"
    assert r.json()["results"]["1"]["source"] == "rules"


def test_categorize_validation():
    headers, _ = new_user()
    assert client.post("/ai/categorize", headers=headers, json={"items": []}).status_code == 422
    too_many = [{"id": str(i), "text": "x"} for i in range(101)]
    assert client.post("/ai/categorize", headers=headers, json={"items": too_many}).status_code == 422
    assert client.post("/ai/categorize", json={"items": [{"id": "1", "text": "x"}]}).status_code == 401


# ---------- POST /ai/chat ----------

def test_chat_no_key_503(monkeypatch):
    monkeypatch.delenv("GEMINI_API_KEY", raising=False)
    headers, _ = new_user()
    r = client.post("/ai/chat", headers=headers, json={"messages": [{"role": "user", "text": "hi"}]})
    assert r.status_code == 503
    assert r.json() == {"detail": "Gemini API key not set on the server (GEMINI_API_KEY)"}


def test_chat_with_mocked_gemini(captured):
    headers, _ = new_user("Chatty")
    r = client.post("/expenses/", headers=headers, json={
        "date": datetime.now().isoformat(), "category": "Food", "amount": 180,
        "description": "bubble tea xyz123", "payment_method": "UPI",
    })
    assert r.status_code == 200, r.text
    captured["response"] = FakeResp({"candidates": [{"content": {"role": "model", "parts": [
        {"text": "You spent 180 on food "}, {"text": "this month 🧋"},
    ]}}]})

    msgs = [
        {"role": "user", "text": "hi"},
        {"role": "model", "text": "hey!"},
        {"role": "user", "text": "how much on food?"},
    ]
    r = client.post("/ai/chat", headers=headers, json={"messages": msgs})
    assert r.status_code == 200, r.text
    assert r.json() == {"reply": "You spent 180 on food this month 🧋"}

    assert captured["url"].endswith("/v1beta/models/gemini-3.5-flash-lite:generateContent")
    assert captured["headers"]["x-goog-api-key"] == "test-key"
    body = captured["json"]
    assert body["contents"] == [{"role": m["role"], "parts": [{"text": m["text"]}]} for m in msgs]
    assert body["generationConfig"] == {"thinkingConfig": {"thinkingLevel": "low"}}
    system = body["systemInstruction"]["parts"][0]["text"]
    assert "money buddy" in system
    assert "bubble tea xyz123" in system and "Food" in system and "180.00" in system and "UPI" in system
    assert len(system) < 3500


@pytest.mark.parametrize("response,detail_part", [
    (FakeResp({"error": {"message": "API key not valid"}}, 400), "API key not valid"),
    (requests.Timeout("slow"), "Timeout"),
    (FakeResp({"candidates": []}), "no reply"),
])
def test_chat_gemini_error_502(captured, response, detail_part):
    captured["response"] = response
    headers, _ = new_user()
    r = client.post("/ai/chat", headers=headers, json={"messages": [{"role": "user", "text": "hi"}]})
    assert r.status_code == 502
    assert detail_part in r.json()["detail"]


def test_chat_validation():
    headers, _ = new_user()
    assert client.post("/ai/chat", headers=headers, json={"messages": []}).status_code == 422
    bad_role = {"messages": [{"role": "system", "text": "hi"}]}
    assert client.post("/ai/chat", headers=headers, json=bad_role).status_code == 422
    assert client.post("/ai/chat", json={"messages": [{"role": "user", "text": "hi"}]}).status_code == 401


# ---- item guess: "Rs 20 at Shree Pan Parlour" -> "Padika", then the category uses that hint ----

def _route(monkeypatch, generate, decisions):
    """requests.post fake that answers generateContent and Decisions calls differently; records bodies."""
    seen = {}

    def fake_post(url, json=None, headers=None, timeout=None):
        kind = "decisions" if url.endswith("/decisions") else "generate"
        seen[kind] = json
        resp = decisions if kind == "decisions" else generate
        if isinstance(resp, Exception):
            raise resp
        return resp

    monkeypatch.setattr(gemini.requests, "post", fake_post)
    monkeypatch.setenv("GEMINI_API_KEY", "test-key")
    monkeypatch.delenv("GEMINI_MODEL", raising=False)
    return seen


def _gen(text):
    return FakeResp({"candidates": [{"content": {"role": "model", "parts": [{"text": text}]}}]})


def test_categorize_guesses_item_and_uses_it_as_hint(monkeypatch):
    seen = _route(
        monkeypatch,
        _gen('{"items": [{"i": 0, "item": "Padika"}, {"i": 1, "item": null}]}'),
        FakeResp({"answers": {"t0": {"choice": "food", "confidence": 0.9}, "t1": {"choice": "other", "confidence": 0.8}}}),
    )
    headers, _ = new_user()
    r = client.post("/ai/categorize", headers=headers, json={"items": [
        {"id": "a", "text": "Rs 20.00 at Shree Pan Parlour via UPI"},
        {"id": "b", "text": "Rs 500.00 at Ramesh Kumar via UPI"},
    ]})
    assert r.status_code == 200, r.text
    res = r.json()["results"]
    assert res["a"] == {"category": "Food", "confidence": 0.9, "source": "gemini", "item": "Padika"}
    assert "item" not in res["b"]  # no guess -> field left out, same shape as before
    # only the short "amount at merchant via method" lines go to Gemini, and the guess becomes the hint
    prompt = seen["generate"]["contents"][0]["parts"][0]["text"]
    assert "0: Rs 20.00 at Shree Pan Parlour via UPI" in prompt
    assert seen["generate"]["generationConfig"]["responseMimeType"] == "application/json"
    assert seen["decisions"]["input"].startswith("#0: Rs 20.00 at Shree Pan Parlour via UPI (probably: Padika)")


@pytest.mark.parametrize("generate", [
    requests.ConnectionError("down"),
    _gen("not json at all"),
    _gen('{"items": [{"i": 99, "item": "Ghost"}, {"i": "0", "item": 5}]}'),  # out of range / wrong types
])
def test_categorize_item_guess_failure_is_harmless(monkeypatch, generate):
    _route(monkeypatch, generate, FakeResp({"answers": {"t0": {"choice": "transportation", "confidence": 0.95}}}))
    headers, _ = new_user()
    r = client.post("/ai/categorize", headers=headers, json={"items": [{"id": "1", "text": "Rs 180 at Uber via UPI"}]})
    assert r.status_code == 200, r.text
    assert r.json()["results"]["1"] == {"category": "Transportation", "confidence": 0.95, "source": "gemini"}


@pytest.mark.parametrize("text, expected", [
    ("Rs 20 at Shree Pan Parlour", "Food"),
    ("Rs 15 at Ramesh Tea Stall", "Food"),
    ("Rs 40 (probably: Padika)", "Food"),
    ("Rs 300 at Glow Beauty Parlour", "Others"),  # "parlour" alone isn't food
])
def test_rule_category_local_shops(text, expected):
    assert gemini.rule_category(text)[0] == expected


# ---------- Spendscape numbers (add members by number) ----------

def test_every_user_has_a_stable_six_digit_number():
    a, _ = new_user("A")
    code = client.get("/users/me", headers=a).json()["code"]
    assert len(code) == 6 and code.isdigit()
    assert client.get("/users/me", headers=a).json()["code"] == code  # same number every time


def test_user_from_before_numbers_gets_one_on_me():
    from app.database import db
    a, a_email = new_user("Old")
    db.users.update_one({"email": a_email}, {"$unset": {"code": ""}})  # as if made before numbers existed
    code = client.get("/users/me", headers=a).json()["code"]
    assert len(code) == 6 and db.users.find_one({"email": a_email})["code"] == code


def test_add_member_by_number():
    a, _ = new_user("A")
    b, b_email = new_user("B")
    gid = new_group(a)
    code = client.get("/users/me", headers=b).json()["code"]
    r = client.post(f"/groups/{gid}/members", json={"code": code}, headers=a)
    assert r.status_code == 200, r.text
    assert r.json()["email"] == b_email
    assert client.post(f"/groups/{gid}/members", json={"code": code}, headers=a).status_code == 400  # already in


@pytest.mark.parametrize("body,status", [
    ({}, 422),                      # neither number nor email
    ({"code": "12345"}, 422),       # not 6 digits
    ({"code": "12ab56"}, 422),
    ({"code": "000000"}, 404),      # nobody has it (numbers start at 100000)
])
def test_add_member_by_number_errors(body, status):
    a, _ = new_user("A")
    gid = new_group(a)
    assert client.post(f"/groups/{gid}/members", json=body, headers=a).status_code == status


# ---------- group type ("split" vs "track") and deleting a group ----------

def _dinner(headers, gid, amount=100):
    return client.post(f"/groups/{gid}/expenses", headers=headers, json={
        "date": datetime.now(timezone.utc).isoformat(), "category": "Food",
        "amount": amount, "description": "Dinner", "split_type": "equal",
    })


def test_group_kind_defaults_to_split():
    a, _ = new_user("A")
    r = client.post("/groups/", json={"name": "Old style"}, headers=a)
    assert r.status_code == 200 and r.json()["kind"] == "split"
    assert client.post("/groups/", json={"name": "X", "kind": "splitwise"}, headers=a).status_code == 422


def test_track_group_adds_up_without_owing():
    a, a_email = new_user("A")
    b, b_email = new_user("B")
    r = client.post("/groups/", json={"name": "Flat", "kind": "track"}, headers=a)
    assert r.status_code == 200 and r.json()["kind"] == "track"
    gid = r.json()["id"]
    assert client.post(f"/groups/{gid}/members", json={"email": b_email}, headers=a).status_code == 200
    assert _dinner(a, gid, 100).status_code == 200   # asks for an equal split: ignored in a track group
    assert _dinner(b, gid, 30).status_code == 200
    rows = {row["email"]: row for row in client.get(f"/groups/{gid}/summary", headers=a).json()}
    assert (rows[a_email]["paid"], rows[a_email]["share"], rows[a_email]["balance"]) == (100, 100, 0)
    assert (rows[b_email]["paid"], rows[b_email]["share"], rows[b_email]["balance"]) == (30, 30, 0)
    assert [g["kind"] for g in client.get("/groups/", headers=b).json() if g["id"] == gid] == ["track"]


def test_delete_group_removes_everything():
    from app.database import db
    a, _ = new_user("A")
    b, b_email = new_user("B")
    gid = new_group(a)
    assert client.post(f"/groups/{gid}/members", json={"email": b_email}, headers=a).status_code == 200
    assert _dinner(a, gid).status_code == 200

    assert client.delete(f"/groups/{gid}", headers=b).status_code == 403   # a member, not the maker
    assert client.delete(f"/groups/{gid}", headers=a).status_code == 200
    assert gid not in [g["id"] for g in client.get("/groups/", headers=b).json()]
    assert client.get(f"/groups/{gid}/expenses/", headers=a).status_code == 404
    assert db.group_members.count_documents({"group_id": gid}) == 0
    assert db.group_expenses.count_documents({"group_id": gid}) == 0


def test_delete_group_errors():
    a, _ = new_user("A")
    gid = new_group(a)
    assert client.delete("/groups/999999", headers=a).status_code == 404
    assert client.delete(f"/groups/{gid}").status_code == 401


# ---------- tags on expenses ----------

def _expense(headers, **extra):
    return client.post("/expenses/", headers=headers, json={
        "date": datetime.now(timezone.utc).isoformat(), "category": "Food", "amount": 20,
        "description": "Chai", "payment_method": "UPI", **extra})


def test_expense_tags_saved_cleaned_and_listed():
    a, _ = new_user("A")
    r = _expense(a, tags=["Goa", "Goa", " trip "])
    assert r.status_code == 200, r.text
    assert r.json()["tags"] == ["Goa", "trip"]  # trimmed, no repeats
    assert _expense(a).json()["tags"] == []     # none given
    listed = client.get("/expenses/", headers=a).json()
    assert sorted(map(tuple, (e["tags"] for e in listed))) == [(), ("Goa", "trip")]


@pytest.mark.parametrize("tags", [["x" * 31], [f"t{i}" for i in range(11)], [""], ["  "]])
def test_expense_tags_rejected(tags):
    a, _ = new_user("A")
    assert _expense(a, tags=tags).status_code == 422


# ---------- PATCH /groups/{id} ----------

def test_edit_group_maker_only():
    maker, _ = new_user("Maker")
    other, other_email = new_user("Other")
    gid = new_group(maker)
    assert client.post(f"/groups/{gid}/members", headers=maker, json={"email": other_email}).status_code == 200

    r = client.patch(f"/groups/{gid}", headers=maker, json={"name": "  Goa 2027 ", "kind": "track"})
    assert r.status_code == 200, r.text
    assert (r.json()["name"], r.json()["kind"]) == ("Goa 2027", "track")
    r = client.patch(f"/groups/{gid}", headers=maker, json={"name": "Goa"})  # kind left out: kept
    assert (r.json()["name"], r.json()["kind"]) == ("Goa", "track")
    assert [g["name"] for g in client.get("/groups/", headers=other).json() if g["id"] == gid] == ["Goa"]

    assert client.patch(f"/groups/{gid}", headers=other, json={"name": "Mine"}).status_code == 403
    assert client.patch(f"/groups/{gid}", headers=maker, json={"name": "  "}).status_code == 422
    assert client.patch(f"/groups/{gid}", headers=maker, json={"kind": "owe"}).status_code == 422
    assert client.patch("/groups/999999", headers=maker, json={"name": "x"}).status_code == 404


# ---------- POST /ai/chat with a photo / PDF ----------

def _gemini_json(obj):
    import json
    return FakeResp({"candidates": [{"content": {"role": "model", "parts": [{"text": json.dumps(obj)}]}}]})


def test_chat_reads_a_bill(captured):
    headers, _ = new_user()
    captured["response"] = _gemini_json({
        "reply": "**DMart**, 12 Dec: atta, milk… total ₹1,234.50",
        "expense": {"merchant": "  DMart\nAvenue ", "amount": "1234.5", "category": "Food",
                    "date": "2026-12-12", "payment_method": "UPI"},
    })
    msgs = [{"role": "user", "text": "Read this bill"}]
    r = client.post("/ai/chat", headers=headers,
                    json={"messages": msgs, "attachment": {"mime_type": "image/jpeg", "data": "aGVsbG8="}})
    assert r.status_code == 200, r.text
    assert r.json() == {"reply": "**DMart**, 12 Dec: atta, milk… total ₹1,234.50", "expense": {
        "merchant": "DMart Avenue", "amount": 1234.5, "category": "Food", "date": "2026-12-12", "payment_method": "UPI"}}

    body = captured["json"]
    assert body["contents"][-1]["parts"] == [{"inlineData": {"mimeType": "image/jpeg", "data": "aGVsbG8="}},
                                             {"text": "Read this bill"}]
    assert body["generationConfig"]["responseMimeType"] == "application/json"
    assert "expense" in body["generationConfig"]["responseSchema"]["properties"]
    assert "attached a photo or PDF" in body["systemInstruction"]["parts"][0]["text"]


@pytest.mark.parametrize("expense", [
    None,
    {"merchant": "Bank", "amount": 0, "category": "Bills"},           # nothing paid
    {"merchant": "Bank", "amount": "lots", "category": "Bills"},      # not a number
])
def test_chat_file_without_a_payment_has_no_expense(captured, expense):
    headers, _ = new_user()
    captured["response"] = _gemini_json({"reply": "It's a bank statement.", "expense": expense})
    r = client.post("/ai/chat", headers=headers, json={
        "messages": [{"role": "user", "text": "what is this"}],
        "attachment": {"mime_type": "application/pdf", "data": "JVBERi0="}})
    assert r.status_code == 200, r.text
    assert r.json() == {"reply": "It's a bank statement."}


def test_chat_bill_odd_fields_are_cleaned(captured):
    headers, _ = new_user()
    captured["response"] = _gemini_json({"reply": "ok", "expense": {
        "merchant": "", "amount": 99, "category": "Groceries", "date": "12/12/2026", "payment_method": "Paytm"}})
    r = client.post("/ai/chat", headers=headers, json={
        "messages": [{"role": "user", "text": "x"}], "attachment": {"mime_type": "image/png", "data": "eA=="}})
    assert r.json()["expense"] == {"merchant": "Bill", "amount": 99.0, "category": "Others"}


@pytest.mark.parametrize("payments,expected", [
    ([{"method": "Cash", "amount": 200}, {"method": "UPI", "amount": "300"}], {"Cash": 200.0, "UPI": 300.0}),
    ([{"method": "UPI", "amount": 100}, {"method": "Cash", "amount": 200}, {"method": "UPI", "amount": 200}],
     {"UPI": 300.0, "Cash": 200.0}),                                                   # two UPI payments
    ([{"method": "UPI", "amount": 500}], None),                                        # one way: not a split
    ([{"method": "Cash", "amount": 200}, {"method": "UPI", "amount": 200}], None),     # doesn't add up
    ([{"method": "Cash", "amount": 200}, {"method": "Paytm", "amount": 300}], None),   # not one of the app's ways
    ([{"method": "Cash"}, "UPI"], None),
    ("Cash and UPI", None),
])
def test_chat_bill_paid_more_than_one_way(captured, payments, expected):
    headers, _ = new_user()
    captured["response"] = _gemini_json({"reply": "ok", "expense": {
        "merchant": "DMart", "amount": 500, "category": "Food", "payments": payments}})
    r = client.post("/ai/chat", headers=headers, json={
        "messages": [{"role": "user", "text": "200 was cash"}],
        "attachment": {"mime_type": "image/png", "data": "eA=="}})
    assert r.status_code == 200, r.text
    assert r.json()["expense"].get("payments") == expected


def test_chat_attachment_validation():
    headers, _ = new_user()
    msgs = [{"role": "user", "text": "x"}]
    for bad in [{"mime_type": "text/html", "data": "eA=="}, {"mime_type": "image/png", "data": ""}]:
        assert client.post("/ai/chat", headers=headers, json={"messages": msgs, "attachment": bad}).status_code == 422


# ---------- GET /fuel (goodreturns page titles; the network is never touched) ----------

from app import fuel  # noqa: E402

TITLES = {
    "petrol": "Petrol Price in Ahmedabad, Petrol Rate Today (16th Dec, 2026), Rs. 102.15/Ltr - Goodreturns",
    "diesel": "Diesel Price in Ahmedabad, Diesel Rate Today (16th Dec 2026) - Rs. 98.27/Ltr - Goodreturns",
    "cng": "CNG Price in Ahmedabad Today Rs. 100.77/Kg (16th Dec, 2026) - Goodreturns",
}


def test_fuel_parse_titles():
    assert fuel.parse(TITLES["petrol"], "petrol") == (102.15, "2026-12-16")
    assert fuel.parse(TITLES["diesel"], "diesel") == (98.27, "2026-12-16")
    assert fuel.parse(TITLES["cng"], "cng") == (100.77, "2026-12-16")
    assert fuel.parse("CNG Price Today Rs. 1500/Kg (1st Jan, 2027)", "cng") == (None, "2027-01-01")  # misread
    assert fuel.parse("", "petrol") == (None, None)


def test_fuel_prices_endpoint_cached(monkeypatch):
    fuel._cache.clear()
    asked = []

    def fake_title(kind, slug):
        asked.append((kind, slug))
        return TITLES[kind].replace("Ahmedabad", "New Delhi")

    monkeypatch.setattr(fuel, "_title", fake_title)
    headers, _ = new_user()
    r = client.get("/fuel", headers=headers, params={"city": "  delhi "})
    assert r.status_code == 200, r.text
    assert r.json() == {"city": "Delhi", "date": "2026-12-16", "petrol": 102.15, "diesel": 98.27, "cng": 100.77}
    assert sorted(asked) == [("cng", "new-delhi"), ("diesel", "new-delhi"), ("petrol", "new-delhi")]

    asked.clear()
    assert client.get("/fuel", headers=headers, params={"city": "DELHI"}).json()["cng"] == 100.77
    assert asked == []  # cached


def test_fuel_unknown_city_502_and_validation(monkeypatch):
    fuel._cache.clear()
    monkeypatch.setattr(fuel, "_title", lambda kind, slug: "")
    headers, _ = new_user()
    assert client.get("/fuel", headers=headers, params={"city": "Atlantis"}).status_code == 502
    assert client.get("/fuel", params={"city": "Pune"}).status_code == 401
    assert client.get("/fuel", headers=headers).status_code == 422


# ---------- card / account numbers never reach Gemini ----------

@pytest.mark.parametrize("text,out", [
    ("Rs 1499 spent on Credit Card XX4321 at AMAZON", "Rs 1499 spent on Credit Card •••• at AMAZON"),
    ("from A/c *7295 to SHOP", "from A/c •••• to SHOP"),
    ("A/C X3456 debited", "A/C •••• debited"),
    ("card 4111 1111 1111 1111 and phone 98765 43210", "card •••• and phone ••••"),
    ("2026-12-16 | Food | 13894.00 | Xerox shop | UPI", "2026-12-16 | Food | 13894.00 | Xerox shop | UPI"),  # untouched
    ("Box 12 at Max 2026", "Box 12 at Max 2026"),
])
def test_scrub(text, out):
    assert gemini.scrub(text) == out


def test_chat_and_categorize_send_no_card_numbers(captured):
    headers, _ = new_user()
    r = client.post("/expenses/", headers=headers, json={
        "date": datetime.now().isoformat(), "category": "Shopping", "amount": 99,
        "description": "Amazon card XX4321", "payment_method": "Credit Card",
    })
    assert r.status_code == 200, r.text
    captured["response"] = FakeResp({"candidates": [{"content": {"parts": [{"text": "ok"}]}}]})
    client.post("/ai/chat", headers=headers, json={"messages": [{"role": "user", "text": "my card is 4111111111111111"}]})
    sent = str(captured["json"])
    assert "4321" not in sent and "4111111111111111" not in sent and "••••" in sent

    captured["response"] = FakeResp({"candidates": [{"content": {"parts": [{"text": '{"items": []}'}]}}]})
    client.post("/ai/categorize", headers=headers, json={"items": [{"id": "a", "text": "₹50 at Shop via UPI, A/c *7295"}]})
    assert "7295" not in str(captured["json"])
