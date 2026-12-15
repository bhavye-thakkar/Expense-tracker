"""MongoDB connection. Set MONGODB_URI (e.g. your Atlas mongodb+srv://... string) in backend/.env or the host's env.

MONGODB_URI=mongomock:// gives an in-memory fake database (used by the tests).
"""
import os

from dotenv import load_dotenv
from pymongo import ASCENDING, MongoClient, ReturnDocument

load_dotenv()

MONGODB_URI = os.getenv("MONGODB_URI", "mongodb://localhost:27017")
DB_NAME = os.getenv("MONGODB_DB", "spendscape")

if MONGODB_URI.startswith("mongomock://"):
    import mongomock

    client = mongomock.MongoClient()
else:
    client = MongoClient(MONGODB_URI, serverSelectionTimeoutMS=15000)

db = client[DB_NAME]

db.users.create_index("email", unique=True)
db.users.create_index("id", unique=True)
# 6-digit "Spendscape number" people share to be added to groups; users from before it have none yet
db.users.create_index("code", unique=True, sparse=True)
db.expenses.create_index([("user_id", ASCENDING), ("id", ASCENDING)])
db.groups.create_index("id", unique=True)
db.group_members.create_index([("group_id", ASCENDING), ("user_id", ASCENDING)], unique=True)
db.group_members.create_index("user_id")
db.group_expenses.create_index([("group_id", ASCENDING), ("id", ASCENDING)])


def next_id(name: str) -> int:
    """Auto-increment integer ids (1, 2, 3...) per collection, so the API and app keep numeric ids."""
    doc = db.counters.find_one_and_update(
        {"_id": name}, {"$inc": {"seq": 1}}, upsert=True, return_document=ReturnDocument.AFTER
    )
    return doc["seq"]


def get_db():
    return db
