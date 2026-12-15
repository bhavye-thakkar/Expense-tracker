import os

# Tests always run on an in-memory fake MongoDB, never the real database in backend/.env.
# Set before the app is imported (load_dotenv doesn't override variables that are already set).
os.environ["MONGODB_URI"] = "mongomock://"
