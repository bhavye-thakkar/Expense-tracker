"""Today's petrol, diesel and CNG prices in an Indian city, read off goodreturns.in.

No free official feed exists (the JSON fuel APIs are paid, and Gemini's Google Search tool isn't in the free tier),
so this reads the <title> of goodreturns' city pages, e.g. "... Petrol Rate Today (16th Dec, 2026), Rs. 102.15/Ltr".
"""
import re
import time
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime

import requests
from fastapi import HTTPException

from .clock import now_ist

URL = "https://www.goodreturns.in/{fuel}-price-in-{city}.html"
UA = "Mozilla/5.0 (Linux; Android 12) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120 Mobile Safari/537.36"
SLUGS = {"delhi": "new-delhi", "bengaluru": "bangalore", "gurugram": "gurgaon"}  # the site's names for these
RANGES = {"petrol": (60, 200), "diesel": (50, 200), "cng": (30, 200)}  # rupees; anything else is a misread
TTL = 6 * 3600  # prices change once a day, at 6 am
_PRICE = re.compile(r"Rs\.\s*([0-9]{2,3}(?:\.[0-9]{1,2})?)\s*/\s*(?:Ltr|Kg)", re.I)
_DATE = re.compile(r"\((\d{1,2})(?:st|nd|rd|th) ([A-Z][a-z]{2}),? (\d{4})\)")
_cache: dict[str, tuple[float, dict]] = {}


def _title(fuel: str, slug: str) -> str:
    """The page's <title>, or "" if there's no page for that city. Reads only the top of the page."""
    try:
        with requests.get(URL.format(fuel=fuel, city=slug), headers={"User-Agent": UA}, timeout=15,
                          stream=True, allow_redirects=False) as r:
            if r.status_code != 200:
                return ""
            head = next(r.iter_content(65536), b"").decode("utf-8", "ignore")
    except requests.RequestException:
        return ""
    m = re.search(r"<title>(.*?)</title>", head, re.S | re.I)
    return m.group(1) if m else ""


def parse(title: str, fuel: str) -> tuple[float | None, str | None]:
    """(price, "YYYY-MM-DD") from a page title; None for what isn't there or isn't a plausible price."""
    m, d = _PRICE.search(title), _DATE.search(title)
    price = float(m.group(1)) if m else None
    lo, hi = RANGES[fuel]
    day = datetime.strptime(" ".join(d.groups()), "%d %b %Y").date().isoformat() if d else None
    return (price if price is not None and lo <= price <= hi else None), day


def prices(city: str) -> dict:
    """{"city", "date", "petrol", "diesel" (per litre), "cng" (per kg)}; a price is None when the site has none.
    Raises HTTPException 502 when it has none at all."""
    # ponytail: cache per worker process, so each worker reads a city's 3 pages once per 6 hours
    city = " ".join(city.split()).title()
    hit = _cache.get(city.lower())
    if hit and time.time() - hit[0] < TTL:
        return hit[1]
    slug = SLUGS.get(city.lower(), city.lower().replace(" ", "-"))
    with ThreadPoolExecutor(3) as pool:
        found = dict(zip(RANGES, pool.map(lambda f: parse(_title(f, slug), f), RANGES)))
    if not any(p for p, _ in found.values()):
        raise HTTPException(status_code=502, detail=f"Couldn't find fuel prices for {city}")
    out = {"city": city, "date": next((d for _, d in found.values() if d), now_ist().date().isoformat())}
    out.update({fuel: p for fuel, (p, _) in found.items()})
    _cache[city.lower()] = (time.time(), out)
    return out
