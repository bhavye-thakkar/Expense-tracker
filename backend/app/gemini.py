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


def chat(system: str, messages: list[dict]) -> str:
    """messages: [{"role": "user"|"model", "text": str}]. Returns the reply text or raises HTTPException."""
    # ponytail: Flash-Lite answers in ~5s; gemini-4-hydrogen timed out (>90s) on a free key. Override with GEMINI_MODEL.
    model = os.getenv("GEMINI_MODEL", "gemini-3.5-flash-lite")
    data = _post(f"{BASE_URL}/models/{model}:generateContent", {
        "systemInstruction": {"parts": [{"text": system}]},
        "contents": [{"role": m["role"], "parts": [{"text": m["text"]}]} for m in messages],
        "generationConfig": {"thinkingConfig": {"thinkingLevel": "low"}},
    })
    try:
        parts = data["candidates"][0]["content"]["parts"]
        reply = "".join(p.get("text", "") for p in parts if not p.get("thought"))
    except (KeyError, IndexError, TypeError, AttributeError):
        reply = ""
    if not reply:
        raise HTTPException(status_code=502, detail="Gemini returned no reply")
    return reply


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
