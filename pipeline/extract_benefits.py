"""Extract one card's benefits from an issuer's public page with Claude, validate them, and show what changed.

Nothing is published automatically: the result is written to a proposal file that a person reviews.
Re-run with --approve to merge a reviewed proposal into the feed.

Usage:
  python pipeline/extract_benefits.py --card-id amex-gold --url https://www.americanexpress.com/us/credit-cards/card/gold-card/
  python pipeline/extract_benefits.py --card-id amex-gold --text-file page.txt     # pasted page text
  python pipeline/extract_benefits.py --card-id amex-gold --approve

Check each site's terms of service before fetching its pages automatically.
"""
from __future__ import annotations

import argparse
import json
import sys
import urllib.request
from datetime import date
from html.parser import HTMLParser
from pathlib import Path

import anthropic

from feed_tools import CATEGORIES, PERIODS, diff_card, validate_card

ROOT = Path(__file__).resolve().parent.parent
FEED = ROOT / "CardSense" / "Resources" / "benefits.json"
PROPOSALS = ROOT / "pipeline" / "proposals"
MODEL = "claude-opus-5-5"


class _Text(HTMLParser):
    """Keeps visible text, drops scripts and styles."""

    def __init__(self):
        super().__init__()
        self.parts, self._skip = [], 0

    def handle_starttag(self, tag, attrs):
        if tag in ("script", "style", "noscript", "svg"):
            self._skip += 1

    def handle_endtag(self, tag):
        if tag in ("script", "style", "noscript", "svg") and self._skip:
            self._skip -= 1

    def handle_data(self, data):
        if not self._skip and data.strip():
            self.parts.append(data.strip())


def fetch_text(url: str) -> str:
    req = urllib.request.Request(url, headers={"User-Agent": "CardSenseBenefitsBot/0.1"})
    with urllib.request.urlopen(req, timeout=30) as r:
        html = r.read().decode("utf-8", errors="replace")
    p = _Text()
    p.feed(html)
    return "\n".join(p.parts)


def _nullable(schema: dict) -> dict:
    return {"anyOf": [schema, {"type": "null"}]}


STR_LIST = {"type": "array", "items": {"type": "string"}}
CAT_LIST = {"type": "array", "items": {"type": "string", "enum": CATEGORIES}}

# What Claude must return. Card identity (id, colors, URL) is kept from the existing entry, not extracted.
SCHEMA = {
    "type": "object",
    "properties": {
        "earnRates": {"type": "array", "items": {
            "type": "object",
            "properties": {"category": {"type": "string", "enum": CATEGORIES},
                           "multiplier": {"type": "number"},
                           "note": _nullable({"type": "string"}),
                           "evidence": {"type": "string"}},
            "required": ["category", "multiplier", "note", "evidence"], "additionalProperties": False}},
        "merchantRates": {"type": "array", "items": {
            "type": "object",
            "properties": {"merchants": STR_LIST, "multiplier": {"type": "number"},
                           "note": _nullable({"type": "string"}), "evidence": {"type": "string"}},
            "required": ["merchants", "multiplier", "note", "evidence"], "additionalProperties": False}},
        "credits": {"type": "array", "items": {
            "type": "object",
            "properties": {"id": {"type": "string"}, "description": {"type": "string"},
                           "amount": {"type": "number"},
                           "resetPeriod": {"type": "string", "enum": PERIODS},
                           "categories": _nullable(CAT_LIST), "merchants": _nullable(STR_LIST),
                           "evidence": {"type": "string"}},
            "required": ["id", "description", "amount", "resetPeriod", "categories", "merchants", "evidence"],
            "additionalProperties": False}},
        "rotating": {"type": "array", "items": {
            "type": "object",
            "properties": {"id": {"type": "string"}, "categories": CAT_LIST, "merchants": _nullable(STR_LIST),
                           "multiplier": {"type": "number"}, "start": {"type": "string"}, "end": {"type": "string"},
                           "activationRequired": {"type": "boolean"}, "capAmount": _nullable({"type": "number"}),
                           "evidence": {"type": "string"}},
            "required": ["id", "categories", "merchants", "multiplier", "start", "end",
                         "activationRequired", "capAmount", "evidence"],
            "additionalProperties": False}},
        "uncertainties": STR_LIST,
    },
    "required": ["earnRates", "merchantRates", "credits", "rotating", "uncertainties"],
    "additionalProperties": False,
}

SYSTEM = f"""You turn a credit card issuer's public benefits page into structured data for a rewards app.

Rules:
- Only include benefits the page states. Never fill gaps from memory; if something is unclear, leave it out and describe it in "uncertainties".
- "evidence" must be a short exact quote from the page that supports the item.
- Map each earning rate to one of these categories: {", ".join(CATEGORIES)}. Use "other" for the base rate on all other purchases.
  Rates that apply only at named merchants go in merchantRates. Rates that apply only through the issuer's travel portal go in merchantRates with the portal's name as the merchant.
- multiplier is points or miles per dollar, or the cash back percentage as a number (3% -> 3).
- Credits: amount in US dollars per reset period. resetPeriod is how often it renews: {", ".join(PERIODS)}.
  Give each credit a short stable id in kebab-case. Set merchants when it only works at named merchants, otherwise categories.
- Rotating bonuses: dates as yyyy-mm-dd. Include only quarters the page names explicitly.
- Put spending caps and conditions in "note"."""


def extract(card: dict, page_text: str) -> dict:
    client = anthropic.Anthropic()
    response = client.beta.messages.create(
        model=MODEL,
        max_tokens=16000,
        thinking={"type": "adaptive"},
        output_config={"effort": "medium", "format": {"type": "json_schema", "schema": SCHEMA}},
        betas=["server-side-fallback-2026-07-01"],
        fallbacks="default",
        system=SYSTEM,
        messages=[{"role": "user", "content":
                   f"Card: {card['issuer']} {card['name']}\n\n<page>\n{page_text}\n</page>"}],
    )
    if response.stop_reason == "refusal":
        sys.exit("Claude declined this request; nothing was changed.")
    if response.stop_reason == "max_tokens":
        sys.exit("The response was cut off; nothing was changed. Try a shorter page.")
    text = next(b.text for b in response.content if b.type == "text")
    return json.loads(text)


def merge(card: dict, extracted: dict) -> dict:
    """Keeps the card's identity fields and swaps in the extracted benefits (without evidence fields)."""
    def strip(items):
        return [{k: v for k, v in item.items() if k != "evidence" and v is not None} for item in items]

    new = dict(card)
    new["earnRates"] = strip(extracted["earnRates"])
    for key in ("merchantRates", "credits", "rotating"):
        items = strip(extracted[key])
        if key == "rotating":
            for b in items:
                b["verified"] = True
        if items:
            new[key] = items
        else:
            new.pop(key, None)
    return new


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--card-id", required=True)
    src = ap.add_mutually_exclusive_group()
    src.add_argument("--url", help="Issuer page to fetch (defaults to the card's sourceURL)")
    src.add_argument("--text-file", help="File containing the page text, if the page needs a browser to render")
    ap.add_argument("--approve", action="store_true", help="Merge the reviewed proposal into benefits.json")
    args = ap.parse_args()

    feed = json.loads(FEED.read_text())
    card = next((c for c in feed["cards"] if c["id"] == args.card_id), None)
    if card is None:
        sys.exit(f"No card with id {args.card_id!r} in {FEED.name}. Add its identity fields first.")
    proposal_path = PROPOSALS / f"{args.card_id}.json"

    if args.approve:
        if not proposal_path.exists():
            sys.exit(f"No proposal at {proposal_path}. Run without --approve first.")
        proposed = json.loads(proposal_path.read_text())["card"]
        proposed["lastVerified"] = date.today().isoformat()
        errors = validate_card(proposed)
        if errors:
            sys.exit("Proposal no longer validates:\n  " + "\n  ".join(errors))
        feed["cards"] = [proposed if c["id"] == args.card_id else c for c in feed["cards"]]
        feed["version"] = date.today().isoformat()
        FEED.write_text(json.dumps(feed, indent=2) + "\n")
        proposal_path.unlink()
        print(f"Merged {args.card_id} into {FEED.relative_to(ROOT)} (version {feed['version']}).")
        return

    page = Path(args.text_file).read_text() if args.text_file else fetch_text(args.url or card["sourceURL"])
    if len(page) < 500:
        print("Warning: very little text came back. The page may need a browser to render; try --text-file.")

    extracted = extract(card, page)
    proposed = merge(card, extracted)
    errors = validate_card(proposed)
    changes = diff_card(card, proposed)

    PROPOSALS.mkdir(exist_ok=True)
    proposal_path.write_text(json.dumps({"card": proposed, "evidence": extracted, "errors": errors}, indent=2) + "\n")

    print(f"\nProposal for {card['issuer']} {card['name']} -> {proposal_path.relative_to(ROOT)}")
    print("\nChanges:" if changes else "\nNo changes from the current entry.")
    for c in changes:
        print("  •", c)
    if extracted["uncertainties"]:
        print("\nClaude was unsure about:")
        for u in extracted["uncertainties"]:
            print("  ?", u)
    if errors:
        print("\nValidation FAILED. This proposal can't be approved until fixed:")
        for e in errors:
            print("  ✗", e)
        sys.exit(1)
    print(f"\nReview the evidence quotes in the proposal file, then run:\n"
          f"  python pipeline/extract_benefits.py --card-id {args.card_id} --approve")


if __name__ == "__main__":
    main()
