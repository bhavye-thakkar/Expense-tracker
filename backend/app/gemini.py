"""Gemini REST calls (plain `requests`) plus the keyword fallback for categorization."""
import json
import logging
import os
import re

import requests
from fastapi import HTTPException

log = logging.getLogger(__name__)
BASE_URL = "https://generativelanguage.googleapis.com/v1beta"
TIMEOUT = 30

SYSTEM_PROMPT = (
    "You are Spendscape's money buddy for Gen Z and millennials: casual, clear, short answers, "
    "emojis ok, never invent numbers. Only quote figures that appear in the user's data below; "
    "if the data doesn't cover a question, say so."
)

# Decisions API choice key -> app category string
CATEGORIES = {
    "food": "Food", "transportation": "Transportation", "shopping": "Shopping",
    "entertainment": "Entertainment", "bills": "Bills", "health": "Health",
    "education": "Education", "other": "Others",
}
CRITERIA = {
    "food": "Restaurants, cafes, tea or chai stalls, snacks, sweets, bakeries, dairy, paan or pan parlour items "
            "like padika, groceries and kirana stores, food delivery (Swiggy, Zomato, Blinkit)",
    "transportation": "Cabs, autos, metro, trains, flights, fuel, parking, tolls (Uber, Ola, Rapido, IRCTC)",
    "shopping": "Online and retail shopping, clothes, electronics (Amazon, Flipkart, Myntra)",
    "entertainment": "Movies, events, streaming, games, music (Netflix, Spotify, BookMyShow)",
    "bills": "Utilities, rent, recharge, subscriptions, EMI, insurance",
    "health": "Pharmacy, doctors, hospitals, labs, gym (Apollo, 1mg, PharmEasy)",
    "education": "Courses, tuition, school or college fees, books (Udemy, Coursera)",
    "other": "Transfers to people, ATM cash, anything else",
}

# First match wins, so the more specific buckets come first ("amazon prime video", "class vi fees").
RULES = [
    ("Entertainment", ["netflix", "spotify", "bookmyshow", "hotstar", "prime video"]),
    ("Education", ["udemy", "coursera", "school", "college", "fees", "byju", "byjus", "byju's"]),
    ("Health", ["pharmacy", "apollo", "1mg", "pharmeasy", "hospital", "clinic"]),
    ("Bills", ["airtel", "jio", "vi", "electricity", "bescom", "broadband", "rent", "emi", "insurance", "lic"]),
    ("Food", ["swiggy", "zomato", "blinkit", "zepto", "bigbasket", "big basket", "dominos", "domino's",
              "pan", "paan", "padika", "chai", "tea", "kirana", "sweets", "bakery", "dairy", "restaurant", "cafe"]),
    ("Transportation", ["uber", "ola", "rapido", "irctc", "metro", "fuel", "petrol", "hpcl", "iocl", "bpcl"]),
    ("Shopping", ["amazon", "flipkart", "myntra", "ajio", "meesho"]),
]
# Whole words only, so "ola" doesn't hit "coca cola" and "vi" doesn't hit "video".
_RULES = [(cat, re.compile(r"\b(?:" + "|".join(map(re.escape, words)) + r")\b")) for cat, words in RULES]


# Masked card/account numbers ("XX4321", "**7295", "A/c X3456") and runs of 9+ digits (card, account, phone numbers).
# Amounts (up to 8 digits) and dates stay.
_NUMBERS = re.compile(r"(?i)(?<![a-z0-9])(?:x+|\*+)\s?\d{2,6}\b|(?<!\d)\d(?:[\s-]?\d){8,}(?!\d)")


def scrub(text: str) -> str:
    """[text] with card and account numbers masked: nothing sent to Gemini carries them."""
    return _NUMBERS.sub("••••", text)


def rule_category(text: str) -> tuple[str, float]:
    """Keyword fallback: (category, confidence)."""
    text = text.lower()
    for category, pattern in _RULES:
        if pattern.search(text):
            return category, 0.7
    return "Others", 0.2


def _post(url: str, body: dict) -> dict:
    key = os.getenv("GEMINI_API_KEY")
    if not key:
        raise HTTPException(status_code=503, detail="Gemini API key not set on the server (GEMINI_API_KEY)")
    try:
        r = requests.post(
            url, json=body, timeout=TIMEOUT,
            headers={"x-goog-api-key": key, "Content-Type": "application/json"},
        )
    except requests.RequestException as e:
        raise HTTPException(status_code=502, detail=f"Gemini request failed ({type(e).__name__})")
    if not r.ok:
        try:
            msg = r.json()["error"]["message"]
        except (ValueError, KeyError, TypeError):
            msg = r.text
        raise HTTPException(status_code=502, detail=f"Gemini error {r.status_code}: {str(msg)[:200]}")
    try:
        data = r.json()
    except ValueError:
        data = None
    if not isinstance(data, dict):
        raise HTTPException(status_code=502, detail="Gemini returned an unreadable response")
    return data


FILE_PROMPT = (
    "The user attached a photo or PDF: a shop bill (DMart, a restaurant, a pharmacy...), a UPI or bank screenshot, "
    "a statement or anything else. Read it; figures from it are fine to quote. Put your answer to their message in "
    "`reply` as markdown. If they only sent the file, say where it's from, the date, the items with prices and the "
    "total. If the file shows money the user paid, put the total paid in `expense`, else set `expense` to null. "
    "If it was paid more than one way (part cash, part UPI), as the file shows or the user says, put each way and "
    "its amount in `payments`; they add up to the total. "
    "Never write out card, account or phone numbers, not even their last digits."
)
BILL_CATEGORIES = ["Food", "Transportation", "Shopping", "Entertainment", "Bills", "Health", "Education", "Others"]
PAY_METHODS = ["Cash", "UPI", "Debit Card", "Credit Card", "Net Banking", "Other"]  # the Add screen's choices
FILE_SCHEMA = {
    "type": "OBJECT",
    "properties": {
        "reply": {"type": "STRING"},
        "expense": {
            "type": "OBJECT",
            "nullable": True,
            "properties": {
                "merchant": {"type": "STRING"},
                "amount": {"type": "NUMBER", "description": "Total paid"},
                "category": {"type": "STRING", "enum": BILL_CATEGORIES},
                "date": {"type": "STRING", "nullable": True, "description": "YYYY-MM-DD"},
                "payment_method": {"type": "STRING", "nullable": True, "enum": PAY_METHODS},
                "payments": {
                    "type": "ARRAY",
                    "nullable": True,
                    "description": "Only when paid more than one way",
                    "items": {
                        "type": "OBJECT",
                        "properties": {"method": {"type": "STRING", "enum": PAY_METHODS}, "amount": {"type": "NUMBER"}},
                        "required": ["method", "amount"],
                    },
                },
            },
            "required": ["merchant", "amount", "category"],
        },
    },
    "required": ["reply"],
}


def _ways(payments, total: float) -> dict | None:
    """{"Cash": 200, "UPI": 300} from Gemini's `payments`; None unless it's two ways or more that add up to total."""
    ways: dict[str, float] = {}
    for p in payments if isinstance(payments, list) else []:
        try:
            method, amount = p["method"], round(float(p["amount"]), 2)
        except (TypeError, ValueError, KeyError):
            return None
        if method not in PAY_METHODS or not amount > 0:
            return None
        ways[method] = round(ways.get(method, 0) + amount, 2)
    return ways if len(ways) > 1 and abs(sum(ways.values()) - total) < 0.01 else None


def _bill(e) -> dict | None:
    """Gemini's `expense`, checked; None if it isn't a usable payment."""
    if not isinstance(e, dict):
        return None
    try:
        amount = round(float(e.get("amount")), 2)
    except (TypeError, ValueError):
        return None
    if not 0 < amount < 1e9:
        return None
    date = e.get("date")
    return {
        "merchant": " ".join(str(e.get("merchant") or "Bill").split())[:60],
        "amount": amount,
        "category": e.get("category") if e.get("category") in BILL_CATEGORIES else "Others",
        "date": date if isinstance(date, str) and re.fullmatch(r"\d{4}-\d{2}-\d{2}", date) else None,
        "payment_method": e.get("payment_method") if e.get("payment_method") in PAY_METHODS else None,
        "payments": _ways(e.get("payments"), amount),
    }


def chat(system: str, messages: list[dict], attachment: dict | None = None) -> dict:
    """messages: [{"role": "user"|"model", "text": str}]; attachment: {"mime_type", "data" (base64)}, sent with the
    last message. Returns {"reply"}, plus "expense" (what an attached bill says was paid, or None) when a file is
    attached. Raises HTTPException."""
    # ponytail: Flash-Lite answers in ~5s; gemini-4-hydrogen timed out (>90s) on a free key. Override with GEMINI_MODEL.
    model = os.getenv("GEMINI_MODEL", "gemini-3.5-flash-lite")
    contents = [{"role": m["role"], "parts": [{"text": scrub(m["text"])}]} for m in messages]
    system = scrub(system)
    config = {"thinkingConfig": {"thinkingLevel": "low"}}
    if attachment:
        # ponytail: the file goes with this one message only; follow-ups work from the reply's text about it.
        contents[-1]["parts"].insert(0, {"inlineData": {"mimeType": attachment["mime_type"], "data": attachment["data"]}})
        system += "\n\n" + FILE_PROMPT
        config.update(responseMimeType="application/json", responseSchema=FILE_SCHEMA)
    data = _post(f"{BASE_URL}/models/{model}:generateContent", {
        "systemInstruction": {"parts": [{"text": system}]},
        "contents": contents,
        "generationConfig": config,
    })
    try:
        parts = data["candidates"][0]["content"]["parts"]
        reply = "".join(p.get("text", "") for p in parts if not p.get("thought"))
    except (KeyError, IndexError, TypeError, AttributeError):
        reply = ""
    if not reply:
        raise HTTPException(status_code=502, detail="Gemini returned no reply")
    if not attachment:
        return {"reply": reply}
    try:
        out = json.loads(reply)
    except ValueError:
        return {"reply": reply}  # it answered in plain text after all: show that
    if not isinstance(out, dict) or not str(out.get("reply") or "").strip():
        raise HTTPException(status_code=502, detail="Gemini returned no reply")
    return {"reply": str(out["reply"]), "expense": _bill(out.get("expense"))}


def decide_categories(items: list[dict]) -> dict:
    """items: [{"id", "text"}]. One Decisions API call for all of them.
    Returns {id: {"category", "confidence"}} for the items Gemini answered; raises HTTPException on failure."""
    data = _post(f"{BASE_URL}/decisions", {
        "model": os.getenv("GEMINI_DECISION_MODEL", "gemini-decision-1"),
        "input": "\n".join(f"#{i}: {' '.join(it['text'].split())}" for i, it in enumerate(items)),
        "questions": {
            f"t{i}": {
                "type": "choice",
                "instructions": f"Which spending category fits transaction #{i} only?",
                "criteria": CRITERIA,
            }
            for i in range(len(items))
        },
    })
    answers = data.get("answers") or {}
    out = {}
    for i, it in enumerate(items):
        answer = answers.get(f"t{i}") or {}
        category = CATEGORIES.get(str(answer.get("choice", "")).lower())
        if category:
            out[it["id"]] = {"category": category, "confidence": float(answer.get("confidence") or 0)}
    return out


ITEM_PROMPT = (
    "Each line is one payment made in India: the amount, where it was paid, and how. Using both the place and "
    "the amount, guess in 1-3 words what was most likely bought, the way people say it locally "
    "(e.g. Rs 20 at a pan parlour -> Padika, Rs 15 at a tea stall -> Chai, Rs 500 at a petrol pump -> Petrol, "
    "Rs 450 at Swiggy -> Food order). Use null for transfers to a person or when there is no good guess.\n"
    'Answer only JSON: {"items": [{"i": <line number>, "item": <string or null>}]}\n\n'
)


def guess_items(items: list[dict]) -> dict:
    """items: [{"id", "text"}] -> {id: "Padika"} for lines Gemini could guess. Raises on any failure."""
    model = os.getenv("GEMINI_MODEL", "gemini-3.5-flash-lite")
    lines = "\n".join(f"{i}: {' '.join(it['text'].split())}" for i, it in enumerate(items))
    data = _post(f"{BASE_URL}/models/{model}:generateContent", {
        "contents": [{"role": "user", "parts": [{"text": ITEM_PROMPT + lines}]}],
        "generationConfig": {"responseMimeType": "application/json"},
    })
    text = "".join(p.get("text", "") for p in data["candidates"][0]["content"]["parts"] if not p.get("thought"))
    out = {}
    for row in json.loads(text).get("items", []):
        i, item = row.get("i"), row.get("item")
        if isinstance(i, int) and 0 <= i < len(items) and isinstance(item, str) and item.strip():
            out[items[i]["id"]] = " ".join(item.split())[:40]
    return out


def categorize(items: list[dict]) -> dict:
    """Guess what was bought (Flash-Lite), then pick a category with that guess as a hint:
    Gemini where it's confident (>= 0.5), keyword rules for everything else. Each step fails soft."""
    items = [{**it, "text": scrub(it["text"])} for it in items]
    try:
        guesses = guess_items(items)
    except Exception as e:  # no key, network, odd response: just no item guesses
        log.warning("Gemini item guess unavailable: %s", e)
        guesses = {}
    hinted = [
        {"id": it["id"], "text": it["text"] + (f" (probably: {guesses[it['id']]})" if it["id"] in guesses else "")}
        for it in items
    ]
    try:
        ai = decide_categories(hinted)
    except Exception as e:  # no key, network, odd response shape: all degrade to rules
        log.warning("Gemini categorize unavailable, using rules: %s", e)
        ai = {}
    results = {}
    for it in hinted:
        hit = ai.get(it["id"])
        if hit and hit["confidence"] >= 0.5:
            results[it["id"]] = {**hit, "source": "gemini"}
        else:
            category, confidence = rule_category(it["text"])
            results[it["id"]] = {"category": category, "confidence": confidence, "source": "rules"}
        results[it["id"]]["item"] = guesses.get(it["id"])
    return results
