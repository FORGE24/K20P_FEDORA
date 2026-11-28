#!/usr/bin/env python3
"""Give the phone internet + time over the USB link, without touching the
host firewall.

  * an HTTP CONNECT proxy on 172.16.42.2:3128 (dnf uses it via /etc/dnf/dnf.conf)
  * a tiny HTTP server on 172.16.42.2:8080/time returning the unix epoch
    (this unit's PMIC RTC is dead, so the clock needs to come from somewhere)

Run it on the host:  python3 build/scripts/host-share.py
Then on the phone:   dnf5 install ...   (proxy= is already in /etc/dnf/dnf.conf)
"""
import socket, select, threading, time, http.server, socketserver

IFACE = '172.16.42.2'

def log(m):
    print("%s %s" % (time.strftime('%H:%M:%S'), m), flush=True)

def handle(c):
    up = None
    try:
        data = c.recv(8192)
        if not data:
            return
        line = data.split(b'\r\n', 1)[0].decode('latin1')
        parts = line.split()
        if len(parts) < 2:
            # keep-alive probe or a client that connected and said nothing
            return
        if parts[0] == 'CONNECT':
            host, port = parts[1].rsplit(':', 1)
            up = socket.create_connection((host, int(port)), timeout=15)
            c.sendall(b'HTTP/1.1 200 Connection established\r\n\r\n')
        else:
            url = parts[1]
            rest = url[7:] if url.startswith('http://') else url
            hostport = rest.split('/', 1)[0]
            host, _, port = hostport.partition(':')
            up = socket.create_connection((host, int(port or 80)), timeout=15)
            path = '/' + rest.split('/', 1)[1] if '/' in rest else '/'
            up.sendall(data.replace(url.encode(), path.encode(), 1))
        while True:
            r, _, _ = select.select([c, up], [], [], 120)
            if not r:
                break
            for s in r:
                try:
                    d = s.recv(65536)
                except OSError:
                    d = b''
                if not d:
                    return
                (up if s is c else c).sendall(d)
    except Exception as e:
        log("ERR %r" % (e,))
    finally:
        for s in (c, up):
            try:
                s and s.close()
            except Exception:
                pass

def serve_proxy(addr):
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind(addr); s.listen(64)
    log("proxy on %s:%d" % addr)
    while True:
        c, _ = s.accept()
        threading.Thread(target=handle, args=(c,), daemon=True).start()

class TimeHandler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        body = str(int(time.time())).encode()
        self.send_response(200)
        self.send_header('Content-Type', 'text/plain')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def log_message(self, *a):
        pass

class TS(socketserver.ThreadingTCPServer):
    allow_reuse_address = True

threading.Thread(target=serve_proxy, args=((IFACE, 3128),), daemon=True).start()
threading.Thread(target=serve_proxy, args=(('127.0.0.1', 3128),), daemon=True).start()
log("time server on %s:8080" % IFACE)
TS((IFACE, 8080), TimeHandler).serve_forever()
