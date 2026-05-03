import os


class Config:
    DB_LINK = os.getenv("DB_LINK")

    if not DB_LINK:
        raise RuntimeError("DB_LINK is not set")