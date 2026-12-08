"""Ad-hoc call as a sandbox user: python api_call.py <email> <password> <METHOD> <path> [json-body]"""
import json,sys,urllib.request as u
def tok(email,pw):
    r=u.Request("http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=sbx",json.dumps({"email":email,"password":pw,"returnSecureToken":True}).encode(),{"Content-Type":"application/json"})
    return json.load(u.urlopen(r))["idToken"]
def call(t,method,path,body=None):
    r=u.Request("http://127.0.0.1:8765/api"+path,json.dumps(body).encode() if body is not None else None,{"Authorization":"Bearer "+t,"Content-Type":"application/json"},method=method)
    try: x=u.urlopen(r); return x.status,json.load(x)
    except u.HTTPError as e: return e.code,e.read().decode()[:300]
if __name__=="__main__":
    t=tok(sys.argv[1],sys.argv[2]); s,b=call(t,sys.argv[3],sys.argv[4],json.loads(sys.argv[5]) if len(sys.argv)>5 else None)
    print(s); print(json.dumps(b,indent=0,ensure_ascii=False)[:1500])
