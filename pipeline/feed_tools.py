"""Validation and diffing for benefits.json. Mirrors FeedValidator / FeedDiff in the iOS app."""
from __future__ import annotations

import re
from datetime import date

CATEGORIES = ["dining", "groceries", "gas", "travel", "transit", "rideshare",
              "streaming", "drugstore", "entertainment", "phone", "other"]
PERIODS = ["weekly", "monthly", "quarterly", "semiannual", "annual", "none"]


def _is_day(s) -> bool:
    try:
        date.fromisoformat(s)
        return True
    except (TypeError, ValueError):
        return False


def validate_card(card: dict) -> list[str]:
    tag = card.get("id") or "(card with no id)"
    errors: list[str] = []
    for key in ("id", "issuer", "name", "network", "colorHex", "rewardUnit", "sourceURL"):
        if not card.get(key):
            errors.append(f"{tag}: missing {key}.")
    pv = card.get("pointValueCents", 0)
    if not (isinstance(pv, (int, float)) and 0 < pv <= 5):
        errors.append(f"{tag}: point value {pv} is outside 0-5 cents.")
    if not str(card.get("sourceURL", "")).startswith("https://"):
        errors.append(f"{tag}: source URL must be https.")
    if not re.fullmatch(r"#?[0-9A-Fa-f]{6}", str(card.get("colorHex", ""))):
        errors.append(f"{tag}: colorHex must be 6 hex digits.")
    if card.get("lastVerified") is not None and not _is_day(card["lastVerified"]):
        errors.append(f"{tag}: lastVerified is not yyyy-mm-dd.")

    rates = card.get("earnRates") or []
    if not rates:
        errors.append(f"{tag}: no earn rates.")
    for r in rates:
        if r.get("category") not in CATEGORIES:
            errors.append(f"{tag}: unknown category {r.get('category')!r}.")
        if not (0 <= r.get("multiplier", -1) <= 25):
            errors.append(f"{tag}: {r.get('category')} multiplier {r.get('multiplier')} is outside 0-25.")
    for r in card.get("merchantRates") or []:
        if not r.get("merchants"):
            errors.append(f"{tag}: merchant rate with no merchants.")
        if not (0 <= r.get("multiplier", -1) <= 25):
            errors.append(f"{tag}: merchant multiplier {r.get('multiplier')} is outside 0-25.")

    seen = set()
    for c in card.get("credits") or []:
        if c.get("id") in seen:
            errors.append(f"{tag}: duplicate credit id {c.get('id')}.")
        seen.add(c.get("id"))
        if not (0 < c.get("amount", 0) <= 2000):
            errors.append(f"{tag}: credit {c.get('id')} amount {c.get('amount')} is outside $0-2000.")
        if c.get("resetPeriod") not in PERIODS:
            errors.append(f"{tag}: credit {c.get('id')} has unknown reset period {c.get('resetPeriod')!r}.")
        if not (c.get("merchants") or c.get("categories")):
            errors.append(f"{tag}: credit {c.get('id')} needs merchants or categories.")

    for b in card.get("rotating") or []:
        if not (_is_day(b.get("start")) and _is_day(b.get("end"))):
            errors.append(f"{tag}: rotating {b.get('id')} has invalid dates.")
        elif b["start"] > b["end"]:
            errors.append(f"{tag}: rotating {b.get('id')} starts after it ends.")
        if not (0 <= b.get("multiplier", -1) <= 25):
            errors.append(f"{tag}: rotating {b.get('id')} multiplier is outside 0-25.")
        if not (b.get("categories") or b.get("merchants")):
            errors.append(f"{tag}: rotating {b.get('id')} needs categories or merchants.")
    return errors


def validate_feed(feed: dict) -> list[str]:
    errors = []
    if not feed.get("version"):
        errors.append("Feed has no version.")
    cards = feed.get("cards") or []
    if not cards:
        errors.append("Feed has no cards.")
    ids = [c.get("id") for c in cards]
    for i in {i for i in ids if ids.count(i) > 1}:
        errors.append(f"{i}: duplicate card id.")
    for c in cards:
        errors.extend(validate_card(c))
    return errors


def diff_card(old: dict | None, new: dict) -> list[str]:
    name = new.get("name", new.get("id"))
    if old is None:
        return [f"Added {new.get('issuer')} {name}."]
    out = []
    o_rates = {r["category"]: r["multiplier"] for r in old.get("earnRates", [])}
    n_rates = {r["category"]: r["multiplier"] for r in new.get("earnRates", [])}
    for cat in CATEGORIES:
        o, n = o_rates.get(cat), n_rates.get(cat)
        if o is not None and n is not None and o != n:
            out.append(f"{name}: {cat} {o}x -> {n}x")
        elif o is None and n is not None:
            out.append(f"{name}: now {n}x on {cat}")
        elif o is not None and n is None:
            out.append(f"{name}: no longer {o}x on {cat}")
    o_cr = {c["id"]: c for c in old.get("credits") or []}
    n_cr = {c["id"]: c for c in new.get("credits") or []}
    for cid, c in n_cr.items():
        prev = o_cr.get(cid)
        if prev is None:
            out.append(f"{name}: new ${c['amount']} {c['description']} ({c['resetPeriod']})")
        elif (prev["amount"], prev["resetPeriod"]) != (c["amount"], c["resetPeriod"]):
            out.append(f"{name}: {c['description']} ${prev['amount']} {prev['resetPeriod']} -> ${c['amount']} {c['resetPeriod']}")
    for cid, c in o_cr.items():
        if cid not in n_cr:
            out.append(f"{name}: removed {c['description']}")
    o_rot = {b["id"] for b in old.get("rotating") or []}
    for b in new.get("rotating") or []:
        if b["id"] not in o_rot:
            out.append(f"{name}: new {b['multiplier']}x on {', '.join(b['categories'])} {b['start']} to {b['end']}")
    return out
