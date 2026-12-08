"""Local stand-in for the Razorpay API (sandbox only, no real keys).

Implements just what Ledger's backend calls through the official razorpay
client (customers, subscriptions create/fetch/cancel), plus two sandbox hooks:

  POST /sbx/pay/{sub_id}   simulate a successful hosted checkout: the
                           subscription goes active and the response carries
                           a payment id + checkout signature signed exactly
                           like Razorpay does (HMAC-SHA256 of
                           "payment_id|subscription_id" with the key secret).
  GET  /sbx/checkout.js    drop-in for https://checkout.razorpay.com/v1/checkout.js
                           whose open() calls /sbx/pay and then the handler.

Usage: python fake_razorpay.py [port]   (default 8766; reads RAZORPAY_KEY_SECRET)
The API is pointed here by SBX_RZP_BASE=http://127.0.0.1:8766 (see run_api.py).
"""
import hashlib
import hmac
import os
import sys
import time
import uuid

import uvicorn
from fastapi import FastAPI, HTTPException, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import Response

SECRET = os.environ.get("RAZORPAY_KEY_SECRET", "sbx_fake_secret")
PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8766
app = FastAPI()
app.add_middleware(CORSMiddleware, allow_origins=["*"], allow_methods=["*"], allow_headers=["*"])
customers: dict = {}
subs: dict = {}


def _id(prefix):
    return f"{prefix}_{uuid.uuid4().hex[:14]}"


@app.post("/v1/customers")
async def create_customer(req: Request):
    body = await req.json()
    c = {"id": _id("cust"), "entity": "customer", **body}
    customers[c["id"]] = c
    return c


@app.post("/v1/subscriptions")
async def create_subscription(req: Request):
    body = await req.json()
    if not body.get("plan_id") or not body.get("total_count"):
        raise HTTPException(400, {"error": {"description": "plan_id and total_count are required"}})
    s = {"id": _id("sub"), "entity": "subscription", "status": "created", "paid_count": 0,
         "current_start": None, "current_end": None, "created_at": int(time.time()), **body}
    subs[s["id"]] = s
    return s


@app.get("/v1/subscriptions/{sid}")
async def fetch_subscription(sid: str):
    if sid not in subs:
        raise HTTPException(400, {"error": {"code": "BAD_REQUEST_ERROR", "description": "The id provided does not exist"}})
    return subs[sid]


@app.post("/v1/subscriptions/{sid}/cancel")
async def cancel_subscription(sid: str):
    if sid not in subs:
        raise HTTPException(400, {"error": {"description": "The id provided does not exist"}})
    subs[sid]["status"] = "cancelled"
    return subs[sid]


@app.post("/sbx/pay/{sid}")
async def simulate_checkout(sid: str):
    s = subs.get(sid)
    if not s:
        raise HTTPException(404, "unknown subscription")
    now = int(time.time())
    start = s.get("start_at") or now
    days = 365 if s["plan_id"].endswith("_y") else 30
    s.update(status="active", current_start=start, current_end=start + days * 86400,
             paid_count=s["paid_count"] + 1, charge_at=start + days * 86400)
    pay_id = _id("pay")
    sig = hmac.new(SECRET.encode(), f"{pay_id}|{sid}".encode(), hashlib.sha256).hexdigest()
    return {"razorpay_payment_id": pay_id, "razorpay_subscription_id": sid, "razorpay_signature": sig}


CHECKOUT_JS = """
window.Razorpay = function (opts) {
  var events = {};
  this.on = function (name, fn) { events[name] = fn; };
  this.open = function () {
    window.__sbxCheckout = { key: opts.key, subscription_id: opts.subscription_id };
    fetch('%BASE%/sbx/pay/' + opts.subscription_id, { method: 'POST' })
      .then(function (r) { if (!r.ok) throw new Error('pay ' + r.status); return r.json(); })
      .then(function (resp) { opts.handler(resp); })
      .catch(function (e) { (events['payment.failed'] || function () {})({ error: { description: String(e) } }); });
  };
};
"""


@app.get("/sbx/checkout.js")
async def checkout_js():
    return Response(CHECKOUT_JS.replace("%BASE%", f"http://127.0.0.1:{PORT}"), media_type="application/javascript")


if __name__ == "__main__":
    uvicorn.run(app, host="127.0.0.1", port=PORT, log_level="warning")
