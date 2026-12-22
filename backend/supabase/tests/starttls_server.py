"""Mail server for mail.test.ts: STARTTLS is required before the sign-in. Usage: starttls_server.py <port> <cert> <key>"""
import ssl, sys, time
from aiosmtpd.controller import Controller
from aiosmtpd.handlers import Sink
from aiosmtpd.smtp import AuthResult

context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(sys.argv[2], sys.argv[3])
check = lambda server, session, envelope, mechanism, data: AuthResult(success=data.password == b"pw", handled=False)
Controller(Sink(), hostname="127.0.0.1", port=int(sys.argv[1]), tls_context=context, require_starttls=True, auth_required=True, authenticator=check).start()
time.sleep(120)
