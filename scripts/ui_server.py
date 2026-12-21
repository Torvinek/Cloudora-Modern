"""Loopback-only UI test counterpart. Runs on the simulator host, outside the app."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import io
import re
import wave
import json
import ssl
import sys
import time

base = "https://localhost:8443/cloud"
sample = "let greeting = \"Hello\"\n"
revision = 1
sample_path = "/cloud/remote.php/dav/files/test/sample.swift"
queue_path = "/cloud/remote.php/dav/files/test/queue-test.txt"
speed_path = "/cloud/remote.php/dav/files/test/speed-test.bin"
speed_sample = bytes(1_100_000)
audio_path = "/cloud/remote.php/dav/files/test/sample.wav"
next_audio_path = "/cloud/remote.php/dav/files/test/track-next.wav"
dav_root = "/webdav/public/"
dav_file = dav_root + "readme.txt"

def make_wave(seconds):
    output = io.BytesIO()
    with wave.open(output, "wb") as file:
        file.setnchannels(1)
        file.setsampwidth(2)
        file.setframerate(8000)
        file.writeframes(b"\0" * (8000 * seconds * 2))
    return output.getvalue()

tracks = {
    audio_path: (make_wave(7), "audio-fixture"),
    next_audio_path: (make_wave(20), "audio-next-fixture"),
}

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
        elif self.path == queue_path:
            time.sleep(20)
            try:
                self.send("Cloudora queue fixture", "text/plain")
            except (BrokenPipeError, ConnectionResetError, ssl.SSLError):
                pass
        elif self.path in tracks:
            self.send_range(*tracks[self.path], mime="audio/wav")
        elif self.path == speed_path:
            self.send_range(speed_sample, "speed-fixture", mime="application/octet-stream")
        elif self.path == "/cloud/status.php":
            self.send({"installed": True, "maintenance": False, "needsDbUpgrade": False, "versionstring": "32.0.0"})
        elif "/cloud/user?" in self.path:
            self.send({"ocs":{"meta":{"statuscode":200},"data":{"id":"test"}}})
        else:
            self.send_error(404)

    def send_range(self, data, etag, mime):
        requested = re.fullmatch(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
        if requested is None:
            self.send_error(400)
            return
        start = int(requested[1])
        end = min(int(requested[2]) if requested[2] else len(data) - 1, len(data) - 1)
        if start > end:
            self.send_error(416)
            return
        self.send_response(206)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(end - start + 1))
        self.send_header("Content-Range", f"bytes {start}-{end}/{len(data)}")
        self.send_header("ETag", f'"{etag}"')
        self.end_headers()
        self.wfile.write(data[start:end+1])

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
        if self.path == dav_root:
            self.send_webdav_listing()
        elif self.path.rstrip("/") == sample_path.rsplit("/", 1)[0]:
            if self.headers.get("Depth") == "0":
                self.send_collection(self.path)
                return
            audio_entries = "".join(f"""
            <d:response><d:href>{path}</d:href><d:propstat><d:prop>
            <d:resourcetype/><d:getcontenttype>audio/wav</d:getcontenttype>
            <d:getcontentlength>{len(audio)}</d:getcontentlength><d:getetag>"{etag}"</d:getetag>
            </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>"""
            for path, (audio, etag) in tracks.items())
            self.send(f"""<d:multistatus xmlns:d="DAV:"><d:response>
            <d:href>{sample_path}</d:href><d:propstat><d:prop>
            <d:resourcetype/><d:getcontenttype>text/plain</d:getcontenttype>
            <d:getcontentlength>{len(sample.encode())}</d:getcontentlength><d:getetag>"{revision}"</d:getetag>
            </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
            <d:response><d:href>{queue_path}</d:href><d:propstat><d:prop>
            <d:resourcetype/><d:getcontenttype>text/plain</d:getcontenttype><d:getcontentlength>22</d:getcontentlength>
            </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
            <d:response><d:href>{speed_path}</d:href><d:propstat><d:prop>
            <d:resourcetype/><d:getcontenttype>application/octet-stream</d:getcontenttype>
            <d:getcontentlength>{len(speed_sample)}</d:getcontentlength><d:getetag>"speed-fixture"</d:getetag>
            </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
            {audio_entries}</d:multistatus>""",
                      "application/xml", 207)
        else:
            self.send('<d:multistatus xmlns:d="DAV:"/>', "application/xml", 207)

    def send_webdav_listing(self):
        if self.headers.get("Authorization") != "Basic ZGF2OmZpeHR1cmU=":
            self.send_error(401)
            return
        depth = self.headers.get("Depth")
        if depth not in ("0", "1"):
            self.send_error(400)
            return
        child = f"""<d:response><d:href>{dav_file}</d:href><d:propstat><d:prop>
        <d:resourcetype/><d:getcontenttype>text/plain</d:getcontenttype>
        </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>""" if depth == "1" else ""
        self.send_collection(dav_root, child)

    def send_collection(self, path, child=""):
        self.send(f"""<d:multistatus xmlns:d="DAV:"><d:response><d:href>{path}</d:href>
        <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop>
        <d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>{child}</d:multistatus>""",
                  "application/xml", 207)

    do_REPORT = do_PROPFIND
    do_SEARCH = do_PROPFIND

server = ThreadingHTTPServer(("127.0.0.1",8443), Handler)
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(sys.argv[1], sys.argv[2])
server.socket = context.wrap_socket(server.socket,server_side=True)
server.serve_forever()
