import socket, ssl, base64, os, struct, sys

# WebSocket smoke test through the Nova MITM proxy.
#   python3 scripts/ws_smoke.py [proxy_port] [host] [path]
PROXY = ("127.0.0.1", int(sys.argv[1]) if len(sys.argv) > 1 else 8885)
HOST = sys.argv[2] if len(sys.argv) > 2 else "ws.postman-echo.com"
PATH = sys.argv[3] if len(sys.argv) > 3 else "/raw"
CA = os.path.expanduser("~/Library/Application Support/ARTEXNova/ca/ca-cert.pem")

raw = socket.create_connection(PROXY, timeout=20)
raw.sendall(f"CONNECT {HOST}:443 HTTP/1.1\r\nHost: {HOST}:443\r\n\r\n".encode())
resp = b""
while b"\r\n\r\n" not in resp:
    resp += raw.recv(4096)
print("CONNECT:", resp.split(b"\r\n")[0].decode())

ctx = ssl.create_default_context(cafile=CA)
tls = ctx.wrap_socket(raw, server_hostname=HOST)
print("TLS:", tls.version(), "cipher:", tls.cipher()[0])

key = base64.b64encode(os.urandom(16)).decode()
req = (f"GET {PATH} HTTP/1.1\r\nHost: {HOST}\r\nUpgrade: websocket\r\n"
       f"Connection: Upgrade\r\nSec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n")
tls.sendall(req.encode())
resp = b""
while b"\r\n\r\n" not in resp:
    resp += tls.recv(4096)
print("WS handshake:", resp.split(b"\r\n")[0].decode())

def send_text(text):
    payload = text.encode()
    mask = os.urandom(4)
    masked = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
    tls.sendall(bytes([0x81, 0x80 | len(payload)]) + mask + masked)

def recv_frame():
    hdr = tls.recv(2)
    if len(hdr) < 2: return None
    opcode = hdr[0] & 0x0f
    length = hdr[1] & 0x7f
    if length == 126: length = struct.unpack(">H", tls.recv(2))[0]
    elif length == 127: length = struct.unpack(">Q", tls.recv(8))[0]
    data = b""
    while len(data) < length:
        chunk = tls.recv(length - len(data))
        if not chunk: break
        data += chunk
    return opcode, data

send_text("hello from nova")
frame = recv_frame()
if not frame:
    print("FAIL: no echo frame")
    sys.exit(1)
print("echo:", frame[0], frame[1].decode(errors="replace"))
tls.close()
print("WS_SMOKE_OK")
