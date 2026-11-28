"""Tiny local server between the CardSense app and Plaid's SANDBOX. Standard library only.

Plaid keys must never ship inside the app, so the app talks to this server instead.

  export PLAID_CLIENT_ID=...    # from dashboard.plaid.com (free sandbox keys)
  export PLAID_SECRET=...       # your *sandbox* secret
  python backend/plaid_server.py

Endpoints the app uses:
  POST /sandbox/connect   links a Plaid test bank (skips the Link UI; sandbox only)
  GET  /accounts          accounts with name, official_name and mask (last 4) - never full numbers
  GET  /transactions      card transactions with Plaid's spending categories

Demo only: the access token is kept in memory for one user.
"""
from __future__ import annotations

import json
import os
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PLAID = "https://sandbox.plaid.com"
INSTITUTION = "ins_109508"  # Plaid's "First Platypus Bank" test institution
STATE: dict[str, str] = {}


def plaid(path: str, body: dict) -> dict:
    body = {"client_id": os.environ["PLAID_CLIENT_ID"], "secret": os.environ["PLAID_SECRET"], **body}
    req = urllib.request.Request(PLAID + path, data=json.dumps(body).encode(),
                                 headers={"Content-Type": "application/json"}, method="POST")
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return json.loads(r.read())
    except urllib.error.HTTPError as e:
        detail = json.loads(e.read() or b"{}")
        raise RuntimeError(detail.get("error_message") or f"Plaid HTTP {e.code}") from None


def connect() -> dict:
    public = plaid("/sandbox/public_token/create",
                   {"institution_id": INSTITUTION, "initial_products": ["transactions"]})["public_token"]
    exchanged = plaid("/item/public_token/exchange", {"public_token": public})
    STATE["access_token"] = exchanged["access_token"]
    return {"item_id": exchanged["item_id"]}


def token() -> str:
    if "access_token" not in STATE:
        raise RuntimeError("No bank connected yet. Call POST /sandbox/connect first.")
    return STATE["access_token"]


def accounts() -> list[dict]:
    data = plaid("/accounts/get", {"access_token": token()})
    return [{"account_id": a["account_id"], "name": a["name"], "official_name": a.get("official_name"),
             "mask": a.get("mask"), "type": a["type"], "subtype": a.get("subtype")} for a in data["accounts"]]


def transactions() -> list[dict]:
    added, cursor = [], STATE.get("cursor")
    while True:
        body = {"access_token": token()}
        if cursor:
            body["cursor"] = cursor
        page = plaid("/transactions/sync", body)
        added += page["added"]
        cursor = page["next_cursor"]
        if not page["has_more"]:
            break
    STATE["cursor"] = cursor
    out = []
    for t in added:
        pfc = t.get("personal_finance_category") or {}
        out.append({"transaction_id": t["transaction_id"], "account_id": t["account_id"], "amount": t["amount"],
                    "date": t["date"], "merchant_name": t.get("merchant_name"), "name": t["name"],
                    "category_primary": pfc.get("primary"), "category_detailed": pfc.get("detailed")})
    return out


class Handler(BaseHTTPRequestHandler):
    routes = {("POST", "/sandbox/connect"): connect, ("GET", "/accounts"): accounts,
              ("GET", "/transactions"): transactions}

    def _handle(self, method: str):
        fn = self.routes.get((method, self.path.split("?")[0]))
        if fn is None:
            return self._send(404, {"error": "Not found"})
        try:
            self._send(200, fn())
        except KeyError as e:
            self._send(500, {"error": f"Missing environment variable {e}"})
        except Exception as e:  # report Plaid errors to the app as readable text
            self._send(502, {"error": str(e)})

    def do_GET(self):
        self._handle("GET")

    def do_POST(self):
        self._handle("POST")

    def _send(self, code: int, payload):
        body = json.dumps(payload).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


if __name__ == "__main__":
    port = int(os.environ.get("PORT", "8787"))
    print(f"CardSense Plaid sandbox server on http://localhost:{port}")
    ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
