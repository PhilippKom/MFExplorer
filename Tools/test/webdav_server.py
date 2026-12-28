#!/usr/bin/env python3
"""Tiny WebDAV server for the network test. Only reachable from this Mac (127.0.0.1), serves one dummy folder.
Usage: webdav_server.py <folder> <port>"""
import os, shutil, sys, time, uuid
from email.utils import formatdate
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import quote, unquote, urlparse
from xml.sax.saxutils import escape

ROOT = os.path.realpath(sys.argv[1])


class DAV(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args): pass

    def local(self, url):
        path = os.path.realpath(os.path.join(ROOT, unquote(urlparse(url).path).strip("/")))
        return path if path == ROOT or path.startswith(ROOT + os.sep) else ROOT

    def body(self):
        if self.headers.get("Transfer-Encoding", "").lower() == "chunked":
            data = b""
            while True:
                size = int(self.rfile.readline().split(b";")[0], 16)
                data += self.rfile.read(size)
                self.rfile.readline()
                if size == 0: return data
        return self.rfile.read(int(self.headers.get("Content-Length") or 0))

    def answer(self, code, data=b"", kind="text/xml; charset=utf-8", **extra):
        self.send_response(code)
        self.send_header("DAV", "1, 2")
        self.send_header("Content-Type", kind)
        for key, value in extra.items(): self.send_header(key.replace("_", "-"), value)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        if self.command != "HEAD": self.wfile.write(data)

    def do_OPTIONS(self):
        self.body()
        self.answer(200, Allow="OPTIONS, GET, HEAD, PUT, DELETE, PROPFIND, PROPPATCH, MKCOL, MOVE, LOCK, UNLOCK")

    def entry(self, path):
        rel = os.path.relpath(path, ROOT)
        is_dir, info = os.path.isdir(path), os.stat(path)
        href = "/" if rel == "." else "/" + quote(rel) + ("/" if is_dir else "")
        kind = "<D:resourcetype><D:collection/></D:resourcetype>" if is_dir else f"<D:resourcetype/><D:getcontentlength>{info.st_size}</D:getcontentlength>"
        created = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(info.st_ctime))
        return (f"<D:response><D:href>{escape(href)}</D:href><D:propstat><D:prop>{kind}"
                f"<D:getlastmodified>{formatdate(info.st_mtime, usegmt=True)}</D:getlastmodified><D:creationdate>{created}</D:creationdate>"
                "</D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>")

    def do_PROPFIND(self):
        self.body()
        path = self.local(self.path)
        if not os.path.exists(path): return self.answer(404)
        paths = [path]
        if self.headers.get("Depth", "1") != "0" and os.path.isdir(path): paths += [os.path.join(path, n) for n in os.listdir(path)]
        self.answer(207, ('<?xml version="1.0" encoding="utf-8"?><D:multistatus xmlns:D="DAV:">' + "".join(map(self.entry, paths)) + "</D:multistatus>").encode())

    def do_PROPPATCH(self):
        self.body()
        self.answer(207, f'<?xml version="1.0"?><D:multistatus xmlns:D="DAV:"><D:response><D:href>{escape(self.path)}</D:href><D:status>HTTP/1.1 200 OK</D:status></D:response></D:multistatus>'.encode())

    def do_GET(self):
        path = self.local(self.path)
        if not os.path.isfile(path): return self.answer(404)
        with open(path, "rb") as f: self.answer(200, f.read(), "application/octet-stream")

    do_HEAD = do_GET

    def do_PUT(self):
        data, path = self.body(), self.local(self.path)
        existed = os.path.exists(path)
        with open(path, "wb") as f: f.write(data)
        self.answer(204 if existed else 201)

    def do_MKCOL(self):
        self.body()
        os.makedirs(self.local(self.path), exist_ok=True)
        self.answer(201)

    def do_DELETE(self):
        self.body()
        path = self.local(self.path)
        if path == ROOT or not os.path.exists(path): return self.answer(404)
        shutil.rmtree(path) if os.path.isdir(path) else os.remove(path)
        self.answer(204)

    def do_MOVE(self):
        self.body()
        os.replace(self.local(self.path), self.local(self.headers["Destination"]))
        self.answer(201)

    def do_LOCK(self):
        self.body()
        token = f"opaquelocktoken:{uuid.uuid4()}"
        path = self.local(self.path)
        if not os.path.exists(path): open(path, "wb").close()
        self.answer(200, ('<?xml version="1.0"?><D:prop xmlns:D="DAV:"><D:lockdiscovery><D:activelock><D:locktype><D:write/></D:locktype>'
                          "<D:lockscope><D:exclusive/></D:lockscope><D:depth>0</D:depth><D:timeout>Second-600</D:timeout>"
                          f"<D:locktoken><D:href>{token}</D:href></D:locktoken></D:activelock></D:lockdiscovery></D:prop>").encode(), Lock_Token=f"<{token}>")

    def do_UNLOCK(self):
        self.body()
        self.answer(204)


ThreadingHTTPServer(("127.0.0.1", int(sys.argv[2])), DAV).serve_forever()
