"""Data access on MongoDB. Every document keeps an integer `id` (see database.next_id) so the API is unchanged.

Collections: users, expenses, groups, group_members, group_expenses (splits embedded), counters.
"""
import csv
import io
import re
import secrets
from collections import defaultdict
from datetime import datetime, timedelta

from fastapi import HTTPException, status
from passlib.context import CryptContext
from pymongo import ReturnDocument

from . import schemas
from .clock import now_ist
from .database import next_id

pwd_context = CryptContext(schemes=["bcrypt"], deprecated="auto")
NO_ID = {"_id": 0}  # never return Mongo's ObjectId; the API uses the integer `id`


class Doc(dict):
    """A Mongo document you can also read as attributes (user.email), like the old ORM objects."""

    def __getattr__(self, name):
        try:
            return self[name]
        except KeyError:
            raise AttributeError(name)

    def __setattr__(self, name, value):
        self[name] = value


def _doc(d):
    return Doc(d) if d is not None else None


def _insert(coll, name: str, doc: dict) -> Doc:
    doc = {"id": next_id(name), **doc}
    coll.insert_one(dict(doc))  # insert a copy: insert_one adds _id to the dict it's given
    return Doc(doc)


def _page(cursor, skip: int, limit: int):
    if skip < 0:
        raise HTTPException(status_code=status.HTTP_422_UNPROCESSABLE_ENTITY, detail="Skip value cannot be negative")
    if limit < 0:
        raise HTTPException(status_code=status.HTTP_422_UNPROCESSABLE_ENTITY, detail="Limit value cannot be negative")
    # limit 0 means "no limit" in Mongo; in SQL it meant "none", so keep that
    return [] if limit == 0 else [Doc(d) for d in cursor.sort("id", 1).skip(skip).limit(limit)]


# ---------------- users ----------------

def get_user(db, user_id: int):
    return _doc(db.users.find_one({"id": user_id}, NO_ID))


def get_user_by_email(db, email: str):
    return _doc(db.users.find_one({"email": email}, NO_ID))


def get_user_by_code(db, code: str):
    return _doc(db.users.find_one({"code": code}, NO_ID))


def _new_code(db) -> str:
    # ponytail: random, not the sequential id, so numbers can't be guessed by counting; 900k codes, retry on a clash.
    while True:
        code = str(100000 + secrets.randbelow(900000))
        if not db.users.find_one({"code": code}):
            return code


def ensure_code(db, user):
    """Gives a user from before Spendscape numbers existed their number; returns the user."""
    if not user.get("code"):
        user["code"] = _new_code(db)
        db.users.update_one({"id": user["id"]}, {"$set": {"code": user["code"]}})
    return user


def create_user(db, user: schemas.UserCreate):
    if not user.password.strip():
        raise HTTPException(status_code=status.HTTP_422_UNPROCESSABLE_ENTITY, detail="Password cannot be empty")
    if not user.full_name.strip():
        raise HTTPException(status_code=status.HTTP_422_UNPROCESSABLE_ENTITY, detail="Full name cannot be empty")
    doc = _insert(db.users, "users", {
        "email": user.email,
        "hashed_password": pwd_context.hash(user.password),
        "full_name": user.full_name,
        "code": _new_code(db),
    })
    doc["expenses"] = []  # schemas.User lists them; a new user has none
    return doc


def update_user_name(db, user, full_name: str):
    db.users.update_one({"id": user.id}, {"$set": {"full_name": full_name}})
    return get_user(db, user.id)


# ---------------- personal expenses ----------------

def get_expenses(db, user_id: int, skip: int = 0, limit: int = 100):
    return _page(db.expenses.find({"user_id": user_id}, NO_ID), skip, limit)


def validate_expense_data(amount: float, category: str, date: datetime):
    if amount < 0:
        raise HTTPException(status_code=status.HTTP_422_UNPROCESSABLE_ENTITY, detail="Amount must be positive")
    if not category.strip():
        raise HTTPException(status_code=status.HTTP_422_UNPROCESSABLE_ENTITY, detail="Category cannot be empty")
    if not date:
        raise HTTPException(status_code=status.HTTP_422_UNPROCESSABLE_ENTITY, detail="Date is required")
    return date


def _expense_fields(expense: schemas.ExpenseCreate) -> dict:
    date = validate_expense_data(expense.amount, expense.category, expense.date)
    if not expense.payment_method.strip():
        raise HTTPException(status_code=status.HTTP_422_UNPROCESSABLE_ENTITY, detail="Payment method cannot be empty")
    return {
        "date": date,
        "category": expense.category,
        "amount": expense.amount,
        "description": expense.description,
        "payment_method": expense.payment_method,
        "tags": list(dict.fromkeys(expense.tags)),  # no repeats, order kept
    }


def create_expense(db, expense: schemas.ExpenseCreate, user_id: int):
    return _insert(db.expenses, "expenses", {**_expense_fields(expense), "user_id": user_id})


def update_expense(db, expense_id: int, expense: schemas.ExpenseCreate, user_id: int):
    """Replaces one of the user's own expenses; None if they have no expense with that id."""
    return _doc(db.expenses.find_one_and_update(
        {"id": expense_id, "user_id": user_id}, {"$set": _expense_fields(expense)},
        projection=NO_ID, return_document=ReturnDocument.AFTER))


def delete_expense(db, expense_id: int, user_id: int):
    expense = db.expenses.find_one_and_delete({"id": expense_id, "user_id": user_id}, projection=NO_ID)
    return _doc(expense)


# ---------------- groups ----------------

def _get_group(db, group_id: int):
    group = db.groups.find_one({"id": group_id}, NO_ID)
    if not group:
        raise HTTPException(status_code=404, detail="Group not found")
    return Doc(group)


def _is_member(db, group_id: int, user_id: int) -> bool:
    return db.group_members.find_one({"group_id": group_id, "user_id": user_id}, {"_id": 1}) is not None


def _member_ids(db, group_id: int) -> list[int]:
    return [m["user_id"] for m in db.group_members.find({"group_id": group_id}).sort("id", 1)]


def _add_member(db, group_id: int, user_id: int) -> Doc:
    return _insert(db.group_members, "group_members",
                   {"user_id": user_id, "group_id": group_id, "joined_at": now_ist()})


def create_group(db, name: str, user_id: int, kind: str = "split", description: str = None):
    group = _insert(db.groups, "groups", {"name": name, "kind": kind, "description": description or None,
                                          "created_by": user_id, "created_at": now_ist()})
    _add_member(db, group.id, user_id)
    return group


def join_group(db, group_id: int, user_id: int):
    group = _get_group(db, group_id)
    if _is_member(db, group.id, user_id):
        raise HTTPException(status_code=400, detail="Already a member")
    return _add_member(db, group.id, user_id)


def search_groups(db, name: str, skip: int = 0, limit: int = 100):
    """Case-insensitive partial match on the group name."""
    return _page(db.groups.find({"name": {"$regex": re.escape(name), "$options": "i"}}, NO_ID), skip, limit)


def get_user_groups(db, user_id: int, skip: int = 0, limit: int = 100):
    ids = [m["group_id"] for m in db.group_members.find({"user_id": user_id})]
    return _page(db.groups.find({"id": {"$in": ids}}, NO_ID), skip, limit)


def get_group_members(db, group_id: int, current_user):
    _get_group(db, group_id)
    if not _is_member(db, group_id, current_user.id):
        raise HTTPException(status_code=403, detail="Not authorized to view this group's members")
    ids = _member_ids(db, group_id)
    users = {u["id"]: Doc(u) for u in db.users.find({"id": {"$in": ids}}, NO_ID)}
    return [users[i] for i in ids if i in users]


def _group_for_member(db, group_id: int, user_id: int):
    group = _get_group(db, group_id)
    if not _is_member(db, group.id, user_id):
        raise HTTPException(status_code=403, detail="Not a member of this group")
    return group


def add_group_member(db, group_id: int, current_user_id: int, email: str = None, code: str = None):
    """Adds someone by their Spendscape number (code) or email."""
    group = _group_for_member(db, group_id, current_user_id)
    user = get_user_by_code(db, code) if code else get_user_by_email(db, email)
    if not user:
        raise HTTPException(status_code=404, detail="No one has that Spendscape number" if code else "User not found")
    if _is_member(db, group.id, user.id):
        raise HTTPException(status_code=400, detail="Already a member")
    _add_member(db, group.id, user.id)
    return user


# ---------------- group expenses (splits embedded) ----------------

def _group_expense_fields(db, group, expense: schemas.GroupExpenseBase, expense_id: int, paid_by: int) -> dict:
    """Everything of a group expense but its ids, with the splits worked out from the group's kind."""
    date = validate_expense_data(expense.amount, expense.category, expense.date)
    if group.get("kind") == "track":
        shares = [(paid_by, expense.amount)]  # nothing is split: the payer carries it, so nobody owes
    elif expense.split_type == "equal":
        members = _member_ids(db, group.id)
        shares = [(uid, expense.amount / len(members)) for uid in members]
    else:
        if not expense.custom_splits:
            raise HTTPException(status_code=400, detail="Custom splits required when split_type is not 'equal'")
        if not abs(sum(expense.custom_splits.values()) - 100) < 0.01:
            raise HTTPException(status_code=400, detail="Split percentages must sum to 100")
        shares = [(uid, pct / 100 * expense.amount) for uid, pct in expense.custom_splits.items()]
    return {
        "date": date,
        "amount": expense.amount,
        "category": expense.category,
        "description": expense.description,
        "split_type": expense.split_type,
        "splits": [
            {"id": next_id("expense_splits"), "expense_id": expense_id, "user_id": uid, "amount": amt, "paid": False}
            for uid, amt in shares
        ],
    }


def create_group_expense(db, group_id: int, expense: schemas.GroupExpenseCreate, paid_by: int):
    group = _get_group(db, group_id)
    if not _is_member(db, group.id, paid_by):
        raise HTTPException(status_code=403, detail="Not a member of this group")
    expense_id = next_id("group_expenses")
    doc = {"id": expense_id, "group_id": group.id, "paid_by": paid_by,
           **_group_expense_fields(db, group, expense, expense_id, paid_by)}
    db.group_expenses.insert_one(dict(doc))
    return Doc(doc)


def update_group_expense(db, group_id: int, expense_id: int, expense: schemas.GroupExpenseCreate, user_id: int):
    """Changes a group expense and splits it again. Who paid stays the same. Same rights as deleting it."""
    group = _get_group(db, group_id)
    old = db.group_expenses.find_one({"id": expense_id, "group_id": group.id}, NO_ID)
    if not old:
        raise HTTPException(status_code=404, detail="Expense not found")
    if old["paid_by"] != user_id and group.created_by != user_id:
        raise HTTPException(status_code=403, detail="Only expense creator or group admin can edit expenses")
    changes = _group_expense_fields(db, group, expense, expense_id, old["paid_by"])
    # a split marked paid stays paid only if its amount didn't change; a new amount is owed in full again
    # (shows as owed, rather than hiding what's still due)
    was = {s["user_id"]: s for s in old.get("splits", [])}
    for s in changes["splits"]:
        o = was.get(s["user_id"])
        s["paid"] = bool(o and o.get("paid") and abs(o["amount"] - s["amount"]) < 0.005)
    db.group_expenses.update_one({"id": expense_id}, {"$set": changes})
    return Doc({**old, **changes})


def set_split_paid(db, group_id: int, expense_id: int, member_id: int, paid: bool, user_id: int):
    """Marks [member_id]'s share of an expense as paid back to whoever paid it (or not). The two of them or the
    group's maker can."""
    group = _group_for_member(db, group_id, user_id)
    e = db.group_expenses.find_one({"id": expense_id, "group_id": group.id}, NO_ID)
    if not e:
        raise HTTPException(status_code=404, detail="Expense not found")
    if user_id not in (member_id, e["paid_by"], group.created_by):
        raise HTTPException(status_code=403, detail="Only the two people in it or the group's maker can mark it")
    if member_id == e["paid_by"]:
        raise HTTPException(status_code=400, detail="Whoever paid owes nothing for it")
    r = db.group_expenses.update_one({"id": expense_id, "splits.user_id": member_id}, {"$set": {"splits.$.paid": paid}})
    if r.matched_count == 0:
        raise HTTPException(status_code=404, detail="They have no share in this expense")
    return {"paid": paid}


def settle_up(db, group_id: int, user_id: int, other_id: int):
    """You and [other_id] have squared up: every unpaid share between you two, both ways, is marked paid."""
    group = _group_for_member(db, group_id, user_id)
    if other_id == user_id or not _is_member(db, group.id, other_id):
        raise HTTPException(status_code=400, detail="Pick someone else in this group")
    count = 0
    for e in db.group_expenses.find({"group_id": group.id, "paid_by": {"$in": [user_id, other_id]}}, NO_ID):
        owes = other_id if e["paid_by"] == user_id else user_id
        splits = e.get("splits", [])
        hits = [s for s in splits if s["user_id"] == owes and not s.get("paid")]
        if hits:
            for s in hits:
                s["paid"] = True
            db.group_expenses.update_one({"id": e["id"]}, {"$set": {"splits": splits}})
            count += len(hits)
    return {"settled": count}


def get_group_expenses(db, group_id: int, user_id: int, skip: int = 0, limit: int = 100):
    if skip < 0:
        raise HTTPException(status_code=status.HTTP_422_UNPROCESSABLE_ENTITY, detail="Skip value cannot be negative")
    if limit < 0:
        raise HTTPException(status_code=status.HTTP_422_UNPROCESSABLE_ENTITY, detail="Limit value cannot be negative")
    _group_for_member(db, group_id, user_id)
    expenses = _page(db.group_expenses.find({"group_id": group_id}, NO_ID), skip, limit)
    for e in expenses:
        e["user_split"] = next((s["amount"] for s in e["splits"] if s["user_id"] == user_id), 0)
        e["is_paid_by_user"] = e["paid_by"] == user_id
    return expenses


def delete_group_expense(db, group_id: int, expense_id: int, user_id: int):
    group = _get_group(db, group_id)
    expense = db.group_expenses.find_one({"id": expense_id, "group_id": group.id})
    if not expense:
        raise HTTPException(status_code=404, detail="Expense not found")
    if expense["paid_by"] != user_id and group.created_by != user_id:
        raise HTTPException(status_code=403, detail="Only expense creator or group admin can delete expenses")
    db.group_expenses.delete_one({"id": expense_id})  # its splits are embedded, so they go with it
    return {"message": "Expense deleted successfully"}


def update_group(db, group_id: int, user_id: int, name: str = None, kind: str = None, description: str = None):
    """Renames a group, changes its kind and/or its description ("" clears it). Only the person who made it can.
    Expenses already in it keep their splits; the new kind applies to the ones added after."""
    group = _get_group(db, group_id)
    if group.created_by != user_id:
        raise HTTPException(status_code=403, detail="Only the person who made the group can edit it")
    changes = {k: v for k, v in {"name": name, "kind": kind}.items() if v is not None}
    if description is not None:
        changes["description"] = description or None
    if changes:
        db.groups.update_one({"id": group.id}, {"$set": changes})
    return Doc({**group, **changes})


def delete_group(db, group_id: int, user_id: int):
    """Deletes a group with its members and expenses. Only the person who made it can."""
    group = _get_group(db, group_id)
    if group.created_by != user_id:
        raise HTTPException(status_code=403, detail="Only the person who made the group can delete it")
    db.group_expenses.delete_many({"group_id": group.id})
    db.group_members.delete_many({"group_id": group.id})
    db.groups.delete_one({"id": group.id})
    return {"message": "Group deleted"}


def remove_group_member(db, group_id: int, member_id: int, user_id: int):
    """Takes someone out of a group: its maker can remove anyone else, and anyone can leave. Only once they're
    settled up, so everyone else's balances still add up. Their expenses stay in the group."""
    group = _group_for_member(db, group_id, user_id)
    if member_id != user_id and group.created_by != user_id:
        raise HTTPException(status_code=403, detail="Only the person who made the group can remove others")
    if member_id == group.created_by:
        raise HTTPException(status_code=400, detail="The person who made the group can't leave it; delete it instead")
    row = next((r for r in get_group_summary(db, group.id, user_id) if r["id"] == member_id), None)
    if row is None:
        raise HTTPException(status_code=404, detail="Not a member of this group")
    if abs(row["balance"]) >= 0.01:
        who = "You" if member_id == user_id else row["full_name"]
        verb = ("get" if who == "You" else "gets") if row["balance"] > 0 else ("owe" if who == "You" else "owes")
        raise HTTPException(status_code=400, detail=f"Settle up first: {who} {verb} {abs(row['balance']):.2f}")
    db.group_members.delete_one({"group_id": group.id, "user_id": member_id})
    return {"message": "Left the group" if member_id == user_id else "Removed from the group"}


def get_group_summary(db, group_id: int, user_id: int):
    group = _group_for_member(db, group_id, user_id)
    # ponytail: sums in Python over the group's expenses; switch to an aggregation pipeline if groups get huge.
    paid, share, repaid = defaultdict(float), defaultdict(float), defaultdict(float)
    for e in db.group_expenses.find({"group_id": group.id}, {"paid_by": 1, "amount": 1, "splits": 1}):
        paid[e["paid_by"]] += e["amount"]
        for s in e.get("splits", []):
            share[s["user_id"]] += s["amount"]
            if s.get("paid") and s["user_id"] != e["paid_by"]:  # paid back: square that much between the two
                repaid[s["user_id"]] += s["amount"]
                repaid[e["paid_by"]] -= s["amount"]
    rows = []
    for user in get_group_members(db, group.id, Doc(id=user_id)):
        p, s = paid[user.id], share[user.id]
        rows.append({
            "id": user.id, "full_name": user.full_name, "email": user.email,
            "paid": round(p, 2), "share": round(s, 2), "balance": round(p - s + repaid[user.id], 2),
        })
    return rows


# ---------------- budgets ----------------
# Kept on the user's document as [{category, limit}]: a list, so a category name never becomes a Mongo field name.

def get_budgets(user) -> dict:
    return {b["category"]: b["limit"] for b in user.get("budgets", [])}


def set_budgets(db, user, budgets: dict) -> dict:
    db.users.update_one({"id": user.id}, {"$set": {"budgets": [{"category": c, "limit": v} for c, v in budgets.items()]}})
    return budgets


# ---------------- CSV export ----------------

def _cell(text) -> str:
    """Text a spreadsheet won't run as a formula (a note like "=HYPERLINK(...)" from someone in a group)."""
    text = "" if text is None else str(text)
    return "'" + text if text[:1] in ("=", "+", "-", "@", "\t", "\r") else text


def _csv_text(header: list, rows) -> str:
    out = io.StringIO()
    out.write("\ufeff")  # BOM, so Excel reads the file as UTF-8 (₹, emoji)
    w = csv.writer(out)
    w.writerow(header)
    w.writerows(rows)
    return out.getvalue()


def expenses_csv(db, user_id: int) -> str:
    rows = (
        [f"{e['date']:%Y-%m-%d}", _cell(e["category"]), f"{e['amount']:.2f}", _cell(e.get("description")),
         _cell(e.get("payment_method")), _cell(" ".join(e.get("tags", [])))]
        for e in db.expenses.find({"user_id": user_id}, NO_ID).sort([("date", 1), ("id", 1)])
    )
    return _csv_text(["Date", "Category", "Amount", "Description", "Payment method", "Tags"], rows)


def group_expenses_csv(db, group_id: int, user_id: int) -> str:
    group = _group_for_member(db, group_id, user_id)
    members = get_group_members(db, group.id, Doc(id=user_id))
    name = {m.id: m.full_name for m in members}

    def row(e):
        share = defaultdict(float)
        for s in e.get("splits", []):
            share[s["user_id"]] += s["amount"]
        return [f"{e['date']:%Y-%m-%d}", _cell(e["category"]), _cell(e.get("description")), f"{e['amount']:.2f}",
                _cell(name.get(e["paid_by"], f"User {e['paid_by']}"))] + [f"{share[m.id]:.2f}" for m in members]

    rows = (row(e) for e in db.group_expenses.find({"group_id": group.id}, NO_ID).sort([("date", 1), ("id", 1)]))
    header = ["Date", "Category", "Description", "Amount", "Paid by"] + [_cell(f"{m.full_name} share") for m in members]
    return _csv_text(header, rows)


# ---------------- AI chat context ----------------

def spending_summary(db, user, now: datetime = None) -> str:
    """Compact plain-text digest of the user's own expenses, for the AI chat prompt."""
    now = now or now_ist()
    this_month = now.replace(day=1, hour=0, minute=0, second=0, microsecond=0)
    last_month = (this_month - timedelta(days=1)).replace(day=1)

    def total(start, end=None):
        rng = {"$gte": start, **({"$lt": end} if end else {})}
        return sum(e["amount"] for e in db.expenses.find({"user_id": user.id, "date": rng}, {"amount": 1}))

    by_cat = defaultdict(float)
    for e in db.expenses.find({"user_id": user.id, "date": {"$gte": now - timedelta(days=90)}},
                              {"category": 1, "amount": 1}):
        by_cat[e["category"]] += e["amount"]
    cats = sorted(by_cat.items(), key=lambda kv: kv[1], reverse=True)[:12]
    recent = db.expenses.find({"user_id": user.id}, NO_ID).sort([("date", -1), ("id", -1)]).limit(30)

    def clean(text, n):
        return " ".join((text or "-").split())[:n]

    lines = [
        f"User: {clean(user.full_name, 40)}. Today: {now:%Y-%m-%d}. Amounts are in the user's currency.",
        f"Spent this month ({this_month:%b %Y}): {total(this_month):.2f}. "
        f"Last month ({last_month:%b %Y}): {total(last_month, this_month):.2f}.",
        "Last 90 days by category: " + (", ".join(f"{clean(c, 25)} {a:.2f}" for c, a in cats) or "none"),
        "Most recent expenses (date | category | amount | description | payment method):",
    ]
    lines += [
        f"{e['date']:%Y-%m-%d} | {clean(e['category'], 25)} | {e['amount']:.2f} | {clean(e.get('description'), 40)}"
        f" | {clean(e.get('payment_method'), 15)}"
        for e in recent
    ] or ["none yet"]
    return "\n".join(lines)[:3000]
