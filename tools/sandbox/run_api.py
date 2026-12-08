"""Start the backend against the Firebase Auth emulator. Usage: python run_api.py <path-to-app/backend>"""
import os, sys
sys.path.insert(0, sys.argv[1])
os.chdir(sys.argv[1])
import firebase_admin
firebase_admin.initialize_app(options={"projectId": os.environ.get("GCLOUD_PROJECT", "ledger-finance-app-49bdc")})  # emulator mode: same verify_id_token path
import uvicorn
if os.environ.get("SBX_RZP_BASE"):  # local Razorpay stub (fake_razorpay.py)
    import razorpay
    razorpay.Client.DEFAULTS["base_url"] = os.environ["SBX_RZP_BASE"]
from main import app
uvicorn.run(app, host="127.0.0.1", port=8765, log_level="warning")
