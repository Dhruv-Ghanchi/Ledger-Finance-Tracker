"""Local SMTP sink for the Ledger sandbox: STARTTLS + AUTH like Gmail, stores every mail as .eml."""
import datetime, os, ssl, sys, time
from pathlib import Path
from aiosmtpd.controller import Controller
from aiosmtpd.smtp import AuthResult
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.x509.oid import NameOID

OUT = Path(sys.argv[1]); OUT.mkdir(parents=True, exist_ok=True)
PORT = int(sys.argv[2])

key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "localhost")])
now = datetime.datetime.now(datetime.timezone.utc)
cert = (x509.CertificateBuilder().subject_name(name).issuer_name(name).public_key(key.public_key())
        .serial_number(1).not_valid_before(now).not_valid_after(now + datetime.timedelta(days=2))
        .sign(key, hashes.SHA256()))
(OUT / "c.pem").write_bytes(cert.public_bytes(serialization.Encoding.PEM))
(OUT / "k.pem").write_bytes(key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.TraditionalOpenSSL, serialization.NoEncryption()))
ctx = ssl.create_default_context(ssl.Purpose.CLIENT_AUTH)
ctx.load_cert_chain(OUT / "c.pem", OUT / "k.pem")


class Handler:
    n = 0
    async def handle_DATA(self, server, session, envelope):
        Handler.n += 1
        (OUT / f"mail_{int(time.time()*1000)}_{Handler.n}.eml").write_bytes(envelope.original_content)
        return "250 OK"


def auth(server, session, envelope, mechanism, data):
    return AuthResult(success=True)


c = Controller(Handler(), hostname="127.0.0.1", port=PORT, tls_context=ctx, require_starttls=True,
               authenticator=auth, auth_require_tls=True)
c.start()
print("smtp sink on", PORT, flush=True)
while True:
    time.sleep(3600)
