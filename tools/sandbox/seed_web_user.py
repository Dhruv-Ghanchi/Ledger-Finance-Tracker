"""Seed a sandbox user with a few entries + an IOU; prints email and password."""
import json, sys, urllib.request, random
FB="http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1/accounts:signUp?key=sbx"; API="http://127.0.0.1:8765/api"
email=f"meera.m{random.randint(1000,9999)}@example.com"; pw="Sandbox2026x"
def req(url, body=None, tok=None, method=None):
    r=urllib.request.Request(url, data=json.dumps(body).encode() if body is not None else None, method=method or ("POST" if body is not None else "GET"), headers={"Content-Type":"application/json", **({"Authorization":"Bearer "+tok} if tok else {})})
    return json.loads(urllib.request.urlopen(r).read())
uid=req(FB,{"email":email,"password":pw,"returnSecureToken":True})["localId"]
# The API blocks unverified email/password accounts: verify via the emulator admin token.
r=urllib.request.Request(FB.replace("accounts:signUp","accounts:update"), data=json.dumps({"localId":uid,"emailVerified":True}).encode(), method="POST", headers={"Content-Type":"application/json","Authorization":"Bearer owner"}); urllib.request.urlopen(r).read()
tok=req(FB.replace("accounts:signUp","accounts:signInWithPassword"),{"email":email,"password":pw,"returnSecureToken":True})["idToken"]
req(API+"/users/sync",{"name":"Meera Iyer"},tok)
for e in [("2026-12-02",45000,"income","personal","Salary","Dec salary (web)"),("2026-12-03",1899.75,"expense","personal","Food","Groceries (web)"),("2026-12-05",12000,"expense","business","Bills","Office rent (web)"),("2026-11-20",250,"expense","personal","Travel","Auto (web)")]:
    req(API+"/entries",dict(zip(["date","amount","type","scope","category","note"],e)),tok)
req(API+"/debts",{"person_name":"Kiran","type":"to_collect","amount":2000,"expected_date":"2026-12-20","note":"lunch split"},tok)
print(email, pw)
