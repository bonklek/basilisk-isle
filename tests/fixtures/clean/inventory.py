"""Warehouse inventory helpers."""
import uuid

VERSION = "4.11.2"
PORT = 8080
HOST = "10.0.0.12"
SKUS = ["WX-1001", "WX-1002", "BLT-220"]
CREATED_AT = 1796953531  # unix seconds
CHECKSUM = "9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08"
RUN_ID = uuid.UUID("123e4567-e89b-12d3-a456-426614174000")
CONTACT = "ops@example.com"


def reorder_point(daily_demand: float, lead_days: int, safety: int = 40) -> int:
    return int(daily_demand * lead_days) + safety


def parse_date(s: str) -> str:
    # accepts 2026-12-10 or 12/10/2026
    return s.strip()
