import http.client
import json
import os
import sqlite3
import threading
import time
import socketserver
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit

ROLE = os.environ.get("ROLE", "web")
FILE = os.environ.get("DATABASE", "lab.db")
LOCK = threading.Lock()
counts = [0, 0., 0]
# Reuse upstream connections: one per hop per request filled the node's connection tracking table.
# The cap makes clients reconnect regularly, so new replicas still receive traffic.
MAX_REUSE = 100
LOCAL = threading.local()
PAGE = """<!doctype html><html lang="en"><meta charset="utf-8">
<title>Campus supplies</title><style>body{max-width:42rem;margin:10vh auto;font:20px system-ui;color:#173350}
button{padding:1em;background:#116859;color:white;border:0;border-radius:6px}</style>
<h1>Campus supplies</h1><p id="item">Loading…</p>
<button disabled id="buy">Reserve one</button><p role="status" id="status"></p>
<h2>Reservations</h2><ol id="history"></ol>
<script>
const el=id=>document.getElementById(id);
async function api(path,method='GET'){
 let r=await fetch(path,{method}); if(!r.ok)throw Error('Service unavailable');return r.json()
}
async function refresh(){
 let item=await api('/item'), rows=await api('/orders');
 el('item').textContent=item.name+' · Rs '+item.price;
 el('history').replaceChildren(...rows.map(row=>{
 let li=document.createElement('li');li.textContent='#'+row.id+' '+row.name;return li}));
 el('buy').disabled=false
}
function fail(e){el('status').textContent=e.message}
el('buy').onclick=async()=>{el('buy').disabled=true;try{
 let row=await api('/orders','POST');el('status').textContent='Reserved #'+row.id;
 await refresh()}catch(e){fail(e)}};
refresh().catch(fail)
</script></html>"""


def connect():
    con = sqlite3.connect(FILE, timeout=2)
    con.row_factory = sqlite3.Row
    return con


def initialize():
    with connect() as con:
        con.executescript("""
        CREATE TABLE IF NOT EXISTS items(id INTEGER PRIMARY KEY,name TEXT,price INTEGER);
        INSERT OR IGNORE INTO items VALUES(1,'Notebook',150);
        CREATE TABLE IF NOT EXISTS orders(id INTEGER PRIMARY KEY,item INTEGER);
        """)


def database(method, path):
    with connect() as con:
        if (method, path) == ('GET', '/item'):
            return dict(con.execute('SELECT * FROM items WHERE id=1').fetchone())
        if path == '/orders':
            if method == 'POST':
                key = con.execute('INSERT INTO orders(item) VALUES(1)').lastrowid
                return {'id': key}
            return [dict(r) for r in con.execute(
                'SELECT orders.id,name FROM orders JOIN items ON items.id=orders.item '
                'ORDER BY orders.id DESC LIMIT 50')]
    raise KeyError(path)


def call(service, path, method='GET'):
    base = urlsplit(os.environ.get(service.upper()+'_URL', 'http://'+service+':8080'))
    pool = LOCAL.__dict__.setdefault('pool', {})
    # Only GET is retried, and only when an idle reused connection had been closed. Writes never reuse one.
    con = pool.pop(base.netloc, None) if method == 'GET' else None
    while True:
        reused = con is not None
        con = con or http.client.HTTPConnection(base.netloc, timeout=4)
        try:
            con.request(method, path)
            response = con.getresponse()
            body = response.read()
        except (OSError, http.client.HTTPException) as error:
            con.close()
            if reused and isinstance(error, (ConnectionError, http.client.BadStatusLine)):
                con = None
                continue
            raise error if isinstance(error, OSError) else OSError(str(error))
        if response.status >= 400:
            con.close()
            raise OSError(f'{service} returned {response.status}')
        if method == 'GET' and not response.will_close:
            pool[base.netloc] = con
        else:
            con.close()
        return json.loads(body)


def route(role, method, path):
    if role == 'db':
        return database(method, path)
    if role == 'web' and method == 'GET' and path == '/':
        return PAGE
    if role in ('web', 'catalog') and (method, path) == ('GET', '/item'):
        return call('catalog' if role == 'web' else 'db', path)
    if role in ('web', 'orders') and path == '/orders':
        if role == 'orders' and method == 'POST':
            call('catalog', '/item')
        return call('orders' if role == 'web' else 'db', path, method)
    raise KeyError(path)


class Handler(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'
    timeout = 30
    disable_nagle_algorithm = True
    served = 0

    def do_GET(self):
        start = time.monotonic()
        status, mime = 200, 'application/json'
        self.rfile.read(int(self.headers.get('Content-Length') or 0))
        self.served += 1
        try:
            if self.path == '/metrics':
                with LOCK:
                    data = ''.join(f'lab_{k} {v}\n' for k, v in zip(
                        ['requests_total','duration_seconds_total','errors_total'], counts))
                mime = 'text/plain; version=0.0.4'
            elif self.path in ('/health', '/ready'):
                if self.path == '/ready':
                    route(ROLE, 'GET', '/orders' if ROLE == 'orders' else '/item')
                    if ROLE == 'web':
                        call('orders', '/orders')
                data = '{"ok":true}'
            else:
                result = route(ROLE, self.command, self.path)
                if isinstance(result, str):
                    mime, data = 'text/html; charset=utf-8', result
                else:
                    data = json.dumps(result)
        except KeyError:
            status, data = 404, '{}'
        except (OSError, sqlite3.Error, ValueError):
            status, data = 503, '{"error":"dependency unavailable"}'
        if self.path not in ('/metrics','/health','/ready'):
            with LOCK:
                counts[0] += 1
                counts[1] += time.monotonic()-start
                counts[2] += int(status >= 400)
        payload = data.encode()
        self.send_response(status)
        self.send_header('Content-Type', mime)
        self.send_header('Content-Length', str(len(payload)))
        if self.served >= MAX_REUSE:
            self.send_header('Connection', 'close')
        self.end_headers()
        self.wfile.write(payload)

    do_POST = do_GET


class Server(ThreadingHTTPServer):
    def server_bind(self):
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address


if __name__ == '__main__':
    if ROLE == 'db':
        initialize()
    server = Server((os.getenv('BIND','127.0.0.1'), int(os.getenv('PORT','8080'))), Handler)
    print(server.server_port, flush=True)
    server.serve_forever()
