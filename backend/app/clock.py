"""The app runs on Indian Standard Time. The server's own clock is UTC on Render, 5:30 behind."""
from datetime import datetime, timedelta, timezone

IST = timezone(timedelta(hours=5, minutes=30))  # India has one zone and no daylight saving


def now_ist() -> datetime:
    """Now in India, without a zone attached: how the phone sends expense dates, so the two compare."""
    return datetime.now(IST).replace(tzinfo=None)


def to_ist(d: datetime) -> datetime:
    """A date sent with a zone ("...Z") as Indian time; one without is Indian time already."""
    return d.astimezone(IST).replace(tzinfo=None) if d.tzinfo else d
