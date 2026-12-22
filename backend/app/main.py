from fastapi import FastAPI, Depends, HTTPException, Query, Response, status
from fastapi.middleware.cors import CORSMiddleware
from fastapi.security import OAuth2PasswordBearer, OAuth2PasswordRequestForm
from typing import List
from jose import JWTError, jwt
from . import crud, fuel, gemini, schemas
from .database import get_db
from collections import defaultdict, deque
from datetime import datetime, timedelta, timezone
import logging
import os
import threading
import time
import urllib.request
from dotenv import load_dotenv

load_dotenv()
log = logging.getLogger(__name__)

app = FastAPI(title="Expense Tracker API")


@app.get("/health")
def health():
    # Render sets RENDER_GIT_COMMIT: shows whether a push is live yet. Unset locally and in tests.
    commit = os.getenv("RENDER_GIT_COMMIT", "")[:7]
    return {"status": "ok", **({"commit": commit} if commit else {})}


def _keep_awake(base_url: str, every: float = 48):
    """Render's free tier sleeps after 15 idle minutes; a request to our own public URL counts as traffic."""
    while True:
        time.sleep(every)
        try:
            urllib.request.urlopen(f"{base_url}/health", timeout=20).read()
        except Exception as e:  # a missed ping is harmless; the next one is 48s away
            log.warning("keep-awake ping failed: %s", e)


# ponytail: one daemon thread per worker process; with several workers each pings, which is fine.
_public_url = os.getenv("RENDER_EXTERNAL_URL")  # Render sets this on web services; unset locally and in tests
if _public_url:
    threading.Thread(target=_keep_awake, args=(_public_url.rstrip("/"),), daemon=True).start()


# Add this new root route
@app.get("/")
async def root():
    return {
        "message": "Welcome to Expense Tracker API",
        "documentation": "/docs",
        "endpoints": {
            "users": "/users/",
            "expenses": "/expenses/",
            "groups": "/groups/"
        },
        "status": "running"
    }


# Which web pages may call the API from a browser (the phone app isn't a browser, so this never affects it).
# Logins are bearer tokens, not cookies, so no credentials mode. CORS_ORIGINS: comma-separated, e.g.
# https://spendscape.example; local dev servers (flutter run -d chrome, docker compose) are always allowed.
app.add_middleware(
    CORSMiddleware,
    allow_origins=[o.strip() for o in os.getenv("CORS_ORIGINS", "").split(",") if o.strip()],
    allow_origin_regex=r"https?://(localhost|127\.0\.0\.1)(:\d+)?",
    allow_methods=["*"],
    allow_headers=["*"],
)

# JWT configuration
SECRET_KEY = os.getenv("SECRET_KEY", "your-secret-key")
ALGORITHM = "HS256"
oauth2_scheme = OAuth2PasswordBearer(tokenUrl="token")


TOKEN_DAYS = 30


def create_access_token(data: dict):
    # ponytail: one token that dies TOKEN_DAYS after it's made; the app swaps it for a fresh one each time it starts
    # (POST /token/refresh), so a phone in use stays logged in and a leaked token stops working within a month.
    # No separate refresh token: without a server-side revocation list it would add nothing. Add both if needed.
    exp = datetime.now(timezone.utc) + timedelta(days=TOKEN_DAYS)
    return jwt.encode({**data, "exp": exp}, SECRET_KEY, algorithm=ALGORITHM)


async def get_current_user(token: str = Depends(oauth2_scheme), db=Depends(get_db)):
    credentials_exception = HTTPException(
        status_code=status.HTTP_401_UNAUTHORIZED,
        detail="Could not validate credentials",
        headers={"WWW-Authenticate": "Bearer"},
    )
    try:
        # ponytail: a token from before logins expired (no "exp") still works, so this change logs nobody out;
        # each phone swaps it for an expiring one at its next start. Once every phone has opened a build from
        # Dec 2026 or later, pass options={"require_exp": True} here to retire the old ones.
        payload = jwt.decode(token, SECRET_KEY, algorithms=[ALGORITHM])
        email: str = payload.get("sub")
        if email is None:
            raise credentials_exception
    except JWTError:
        raise credentials_exception
    user = crud.get_user_by_email(db, email=email)
    if user is None:
        raise credentials_exception
    return user


# ---- rate limits ----
_hits = defaultdict(deque)  # key -> times of recent hits
_hits_lock = threading.Lock()


def _rate_limit(key: str, limit: int, seconds: int, count: bool = True):
    """429 once `key` has `limit` hits in the last `seconds`; otherwise counts this one (unless count=False)."""
    # ponytail: in this process's memory, so each worker or instance counts on its own and a restart forgets.
    # One instance on Render today; move the counts to Redis or Mongo if the API ever runs on several.
    now = time.monotonic()
    with _hits_lock:
        if len(_hits) > 10_000:  # a spray of made-up emails can't grow this forever
            for k in [k for k, q in _hits.items() if not q or q[-1] < now - 3600]:
                del _hits[k]
        q = _hits[key]
        while q and q[0] <= now - seconds:
            q.popleft()
        if len(q) >= limit:
            raise HTTPException(
                status_code=status.HTTP_429_TOO_MANY_REQUESTS,
                detail="Too many tries. Wait a few minutes and try again.",
                headers={"Retry-After": str(int(q[0] + seconds - now) + 1)},
            )
        if count:
            q.append(now)


@app.post("/token")
async def login(form_data: OAuth2PasswordRequestForm = Depends(), db=Depends(get_db)):
    # 5 wrong passwords for one email in 5 minutes locks that email for the rest of the 5 minutes
    key = "login:" + form_data.username.strip().lower()
    _rate_limit(key, 5, 300, count=False)
    user = crud.get_user_by_email(db, form_data.username)
    if not user or not crud.pwd_context.verify(form_data.password, user.hashed_password):
        _rate_limit(key, 5, 300)
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Incorrect email or password",
            headers={"WWW-Authenticate": "Bearer"},
        )
    access_token = create_access_token(data={"sub": user.email})
    return {"access_token": access_token, "token_type": "bearer"}


@app.post("/token/refresh")
def refresh_token(current_user=Depends(get_current_user)):
    """A fresh TOKEN_DAYS login for a login that still works; the app calls it at every start."""
    return {"access_token": create_access_token(data={"sub": current_user.email}), "token_type": "bearer"}


@app.post("/users/", response_model=schemas.User)
def create_user(user: schemas.UserCreate, db=Depends(get_db)):
    db_user = crud.get_user_by_email(db, email=user.email)
    if db_user:
        raise HTTPException(status_code=400, detail="Email already registered")
    return crud.create_user(db=db, user=user)


@app.get("/users/me", response_model=schemas.UserProfile)
def read_me(db=Depends(get_db), current_user=Depends(get_current_user)):
    return crud.ensure_code(db, current_user)


@app.patch("/users/me", response_model=schemas.UserProfile)
def update_me(
    body: schemas.UserUpdate,
    db=Depends(get_db),
    current_user=Depends(get_current_user)
):
    return crud.update_user_name(db, current_user, body.full_name)


def _csv(text: str, name: str) -> Response:
    return Response(text, media_type="text/csv; charset=utf-8",
                    headers={"Content-Disposition": f'attachment; filename="{name}"'})


@app.get("/expenses/export")
def export_expenses(db=Depends(get_db), current_user=Depends(get_current_user)):
    """Every expense of yours as a CSV file, oldest first."""
    return _csv(crud.expenses_csv(db, current_user.id), "spendscape-expenses.csv")


@app.get("/budgets", response_model=schemas.BudgetMap)
def read_budgets(current_user=Depends(get_current_user)):
    """Your monthly limit per category."""
    return crud.get_budgets(current_user)


@app.put("/budgets", response_model=schemas.BudgetMap)
def replace_budgets(budgets: schemas.BudgetMap, db=Depends(get_db), current_user=Depends(get_current_user)):
    """Replaces all your budgets; a category left out has none."""
    return crud.set_budgets(db, current_user, budgets)


@app.get("/expenses/", response_model=List[schemas.Expense])
def read_expenses(
    skip: int = 0,
    limit: int = 100,
    db=Depends(get_db),
    current_user=Depends(get_current_user)
):
    expenses = crud.get_expenses(db, user_id=current_user.id, skip=skip, limit=limit)
    return expenses


@app.post("/expenses/", response_model=schemas.Expense)
def create_expense(
    expense: schemas.ExpenseCreate,
    db=Depends(get_db),
    current_user=Depends(get_current_user)
):
    return crud.create_expense(db=db, expense=expense, user_id=current_user.id)


@app.put("/expenses/{expense_id}", response_model=schemas.Expense)
def update_expense(
    expense_id: int,
    expense: schemas.ExpenseCreate,
    db=Depends(get_db),
    current_user=Depends(get_current_user)
):
    updated = crud.update_expense(db, expense_id=expense_id, expense=expense, user_id=current_user.id)
    if updated is None:
        raise HTTPException(status_code=404, detail="Expense not found")
    return updated


@app.delete("/expenses/{expense_id}")
def delete_expense(
    expense_id: int,
    db=Depends(get_db),
    current_user=Depends(get_current_user)
):
    expense = crud.delete_expense(db=db, expense_id=expense_id, user_id=current_user.id)
    if expense is None:
        raise HTTPException(status_code=404, detail="Expense not found")
    return {"message": "Expense deleted successfully"}


@app.post("/groups/", response_model=schemas.Group)
def create_group(
    group: schemas.GroupCreate,
    current_user=Depends(get_current_user),
    db=Depends(get_db)
):
    return crud.create_group(db, group.name, current_user.id, group.kind, group.description)


@app.patch("/groups/{group_id}", response_model=schemas.Group)
def update_group(
    group_id: int,
    body: schemas.GroupUpdate,
    db=Depends(get_db),
    current_user=Depends(get_current_user)
):
    return crud.update_group(db, group_id, current_user.id, body.name, body.kind, body.description)


@app.delete("/groups/{group_id}")
def delete_group(
    group_id: int,
    db=Depends(get_db),
    current_user=Depends(get_current_user)
):
    return crud.delete_group(db, group_id, current_user.id)


@app.post("/groups/{group_id}/join")
def join_group(
    group_id: int,
    current_user=Depends(get_current_user),
    db=Depends(get_db)
):
    return crud.join_group(db, group_id, current_user.id)


@app.get("/groups/", response_model=list[schemas.Group])
def list_user_groups(
    skip: int = 0,
    limit: int = 100,
    current_user=Depends(get_current_user),
    db=Depends(get_db)
):
    """List all groups that the current user is a member of"""
    return crud.get_user_groups(db, current_user.id, skip=skip, limit=limit)


@app.post("/groups/{group_id}/expenses", response_model=schemas.GroupExpense)
def create_group_expense(
    group_id: int,
    expense: schemas.GroupExpenseCreate,
    current_user=Depends(get_current_user),
    db=Depends(get_db)
):
    return crud.create_group_expense(db, group_id, expense, current_user.id)


@app.get("/groups/{group_id}/expenses/", response_model=list[schemas.GroupExpense])
def list_group_expenses(
    group_id: int,
    skip: int = 0,
    limit: int = 100,
    current_user=Depends(get_current_user),
    db=Depends(get_db)
):
    return crud.get_group_expenses(
        db,
        group_id=group_id,
        user_id=current_user.id,
        skip=skip,
        limit=limit
    )


@app.put("/groups/{group_id}/expenses/{expense_id}", response_model=schemas.GroupExpense)
def update_group_expense(
    group_id: int,
    expense_id: int,
    expense: schemas.GroupExpenseCreate,
    current_user=Depends(get_current_user),
    db=Depends(get_db)
):
    return crud.update_group_expense(db, group_id, expense_id, expense, current_user.id)


@app.delete("/groups/{group_id}/expenses/{expense_id}")
def delete_group_expense(
    group_id: int,
    expense_id: int,
    current_user=Depends(get_current_user),
    db=Depends(get_db)
):
    return crud.delete_group_expense(
        db,
        group_id=group_id,
        expense_id=expense_id,
        user_id=current_user.id
    )


# Added a new endpoint to search groups by name
@app.get("/groups/search/", response_model=list[schemas.Group])
def search_groups(
    name: str,
    skip: int = 0,
    limit: int = 100,
    db=Depends(get_db)
):
    """Search for groups by name (case-insensitive partial match)"""
    return crud.search_groups(db, name, skip=skip, limit=limit)


@app.get("/groups/{group_id}/members/", response_model=List[schemas.GroupMemberBase])
def get_group_members(
    group_id: int,
    db=Depends(get_db),
    current_user=Depends(get_current_user)
):
    """Get all members of a specific group"""
    return crud.get_group_members(db, group_id=group_id, current_user=current_user)


@app.post("/groups/{group_id}/members", response_model=schemas.GroupMemberBase)
def add_group_member(
    group_id: int,
    body: schemas.MemberAdd,
    db=Depends(get_db),
    current_user=Depends(get_current_user)
):
    return crud.add_group_member(db, group_id, current_user.id, email=body.email, code=body.code)


@app.get("/groups/{group_id}/export")
def export_group(group_id: int, db=Depends(get_db), current_user=Depends(get_current_user)):
    """A group's expenses as a CSV file, with each member's share. Members only."""
    return _csv(crud.group_expenses_csv(db, group_id, current_user.id), f"spendscape-group-{group_id}.csv")


@app.delete("/groups/{group_id}/members/{member_id}")
def remove_group_member(
    group_id: int,
    member_id: int,
    db=Depends(get_db),
    current_user=Depends(get_current_user)
):
    """The group's maker removes someone, or you leave (your own id). Only when they're settled up."""
    return crud.remove_group_member(db, group_id, member_id, current_user.id)


@app.put("/groups/{group_id}/expenses/{expense_id}/splits/{member_id}")
def set_split_paid(
    group_id: int,
    expense_id: int,
    member_id: int,
    body: schemas.SplitPaid,
    db=Depends(get_db),
    current_user=Depends(get_current_user)
):
    """Marks one person's share of an expense as paid back, or not."""
    return crud.set_split_paid(db, group_id, expense_id, member_id, body.paid, current_user.id)


@app.post("/groups/{group_id}/settle")
def settle_up(
    group_id: int,
    body: schemas.SettleUp,
    db=Depends(get_db),
    current_user=Depends(get_current_user)
):
    """You and someone else squared up: every unpaid share between you two is marked paid."""
    return crud.settle_up(db, group_id, current_user.id, body.with_user_id)


@app.get("/groups/{group_id}/summary", response_model=List[schemas.MemberSummary])
def group_summary(
    group_id: int,
    db=Depends(get_db),
    current_user=Depends(get_current_user)
):
    return crud.get_group_summary(db, group_id, current_user.id)


@app.post("/ai/chat", response_model=schemas.ChatReply, response_model_exclude_none=True)
def ai_chat(
    body: schemas.ChatRequest,
    db=Depends(get_db),
    current_user=Depends(get_current_user)
):
    _rate_limit(f"chat:{current_user.id}", 60, 3600)  # each call costs Gemini tokens
    system = gemini.SYSTEM_PROMPT + "\n\n" + crud.spending_summary(db, current_user)
    attachment = body.attachment.model_dump() if body.attachment else None
    return gemini.chat(system, [m.model_dump() for m in body.messages], attachment)


@app.get("/fuel", response_model=schemas.FuelPrices)
def fuel_prices(
    city: str = Query(min_length=2, max_length=40),
    current_user=Depends(get_current_user)
):
    """Today's petrol, diesel and CNG prices in an Indian city (cached 6 hours)."""
    return fuel.prices(city)


@app.post("/ai/categorize", response_model=schemas.CategorizeResponse, response_model_exclude_none=True)
def ai_categorize(
    body: schemas.CategorizeRequest,
    current_user=Depends(get_current_user)
):
    _rate_limit(f"categorize:{current_user.id}", 120, 3600)
    return {"results": gemini.categorize([it.model_dump() for it in body.items])}


if __name__ == "__main__":
    import uvicorn
    uvicorn.run(app, host="0.0.0.0", port=8000)
