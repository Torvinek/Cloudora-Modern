"""Loopback-only UI test counterpart. Runs on the simulator host, outside the app."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import ssl
import sys

base = "https://localhost:8443/cloud"
sample = "let greeting = \"Hello\"\n"
revision = 1
sample_path = "/cloud/remote.php/dav/files/test/sample.swift"

class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def send(self, value, mime="application/json", status=200, etag=None):
        body = value.encode() if isinstance(value, str) else json.dumps(value).encode()
        self.send_response(status)
        self.send_header("Content-Type", mime)
        if etag is not None:
            self.send_header("ETag", f'"{etag}"')
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        if self.path.endswith("/login/v2"):
            self.send({"login":base+"/grant", "poll":{"endpoint":base+"/poll","token":"ui-session"}})
        elif self.path.endswith("/poll"):
            self.send({"server":base,"loginName":"test","appPassword":"fixture"})
        else:
            self.send_error(404)

    def do_GET(self):
        if self.path.endswith("/grant"):
            self.send("Cloudora UI test authorization", "text/plain")
        elif self.path == sample_path:
            self.send(sample, "text/plain", etag=revision)
        elif "/cloud/user?" in self.path:
            self.send({"ocs":{"meta":{"statuscode":200},"data":{"id":"test"}}})
        else:
            self.send_error(404)

    def do_PUT(self):
        global sample, revision
        if self.path != sample_path:
            self.send_error(404)
            return
        if self.headers.get("If-Match") != f'"{revision}"':
            self.send_error(412)
            return
        try:
            candidate = self.rfile.read(int(self.headers["Content-Length"])).decode()
        except (ValueError, KeyError):
            self.send_error(400)
            return
        sample = candidate
        revision += 1
        self.send("", status=204, etag=revision)

    def do_PROPFIND(self):
        if self.path.rstrip("/") == sample_path.rsplit("/", 1)[0]:
            self.send(f"""<d:multistatus xmlns:d="DAV:"><d:response>
            <d:href>{sample_path}</d:href><d:propstat><d:prop>
            <d:resourcetype/><d:getcontenttype>text/plain</d:getcontenttype>
            <d:getcontentlength>{len(sample.encode())}</d:getcontentlength><d:getetag>"{revision}"</d:getetag>
            </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>""",
                      "application/xml", 207)
        else:
            self.send('<d:multistatus xmlns:d="DAV:"/>', "application/xml", 207)

    do_REPORT = do_PROPFIND
    do_SEARCH = do_PROPFIND

server = ThreadingHTTPServer(("127.0.0.1",8443), Handler)
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(sys.argv[1], sys.argv[2])
server.socket = context.wrap_socket(server.socket,server_side=True)
server.serve_forever()
