"""Scores the AI extraction against cards you labeled by hand (the rubric's A3 check).

Put hand-labeled cards in pipeline/gold/<card-id>.json (same shape as a card in benefits.json),
run extract_benefits.py for each card (without --approve), then:

  python pipeline/evaluate.py

It reports precision and recall for earn rates and credits, plus every mismatch.
"""
from __future__ import annotations

import json
from pathlib import Path

HERE = Path(__file__).resolve().parent


def rate_facts(card: dict) -> set:
    facts = {("rate", r["category"], float(r["multiplier"])) for r in card.get("earnRates", [])}
    for r in card.get("merchantRates") or []:
        for m in r["merchants"]:
            facts.add(("merchant", m.lower(), float(r["multiplier"])))
    return facts


def credit_facts(card: dict) -> set:
    return {("credit", float(c["amount"]), c["resetPeriod"]) for c in card.get("credits") or []}


def main():
    gold_dir, prop_dir = HERE / "gold", HERE / "proposals"
    golds = sorted(gold_dir.glob("*.json")) if gold_dir.exists() else []
    if not golds:
        raise SystemExit("No hand-labeled cards in pipeline/gold/. Label a few first.")

    totals = {"tp": 0, "fp": 0, "fn": 0}
    for gold_path in golds:
        prop_path = prop_dir / gold_path.name
        if not prop_path.exists():
            print(f"- {gold_path.stem}: no proposal yet, skipped")
            continue
        gold = json.loads(gold_path.read_text())
        pred = json.loads(prop_path.read_text())["card"]
        g = rate_facts(gold) | credit_facts(gold)
        p = rate_facts(pred) | credit_facts(pred)
        tp, fp, fn = len(g & p), len(p - g), len(g - p)
        totals["tp"] += tp; totals["fp"] += fp; totals["fn"] += fn
        print(f"- {gold_path.stem}: {tp} correct, {fp} wrong or extra, {fn} missed")
        for f in sorted(p - g, key=str):
            print("    extra:  ", f)
        for f in sorted(g - p, key=str):
            print("    missed: ", f)

    tp, fp, fn = totals["tp"], totals["fp"], totals["fn"]
    precision = tp / (tp + fp) if tp + fp else 0
    recall = tp / (tp + fn) if tp + fn else 0
    print(f"\nPrecision {precision:.0%} (of facts extracted, how many were right)")
    print(f"Recall    {recall:.0%} (of real facts, how many were found)")


if __name__ == "__main__":
    main()
