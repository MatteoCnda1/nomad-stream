#!/usr/bin/env python3
"""Client minimal (bibliothèque standard) de l'API websocket des télés Samsung Tizen.
Installé dans le LXC 105 (/root/samsung_ws.py), d'où la télé a été appairée.

  samsung_ws.py pair              -> se connecte ; la télé affiche une demande d'autorisation.
                                     Le jeton accordé est enregistré dans TOKEN_FILE.
  samsung_ws.py apps              -> liste les applis installées
  samsung_ws.py browser URL       -> ouvre le navigateur de la télé sur URL
  samsung_ws.py launch APPID [META] -> lance une appli (DEEP_LINK, META facultatif)
  samsung_ws.py key KEY_RIGHT …  -> envoie des touches de télécommande

Le jeton n'est jamais affiché.
"""
import base64, json, os, socket, ssl, struct, sys, time

TV = os.environ.get("TV_IP", "192.168.1.11")
NAME = os.environ.get("TV_CLIENT_NAME", "Nomad Stream")
TOKEN_FILE = os.environ.get("TV_TOKEN_FILE", "/root/.nomad-tv-token")


def connect(path):
    raw = socket.create_connection((TV, 8002), timeout=15)
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    ctx.set_ciphers("DEFAULT:@SECLEVEL=0")
    s = ctx.wrap_socket(raw, server_hostname=TV)
    key = base64.b64encode(os.urandom(16)).decode()
    s.sendall((f"GET {path} HTTP/1.1\r\nHost: {TV}:8002\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
               f"Sec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n").encode())
    buf = b""
    while b"\r\n\r\n" not in buf:
        chunk = s.recv(4096)
        if not chunk:
            raise SystemExit("connexion fermée pendant la poignée de main")
        buf += chunk
    head, rest = buf.split(b"\r\n\r\n", 1)
    status = head.split(b"\r\n", 1)[0].decode()
    if " 101 " not in status:
        raise SystemExit("refus de la télé : " + status)
    return s, rest


class WS:
    def __init__(self, path):
        self.s, self.buf = connect(path)

    def _read(self, n):
        while len(self.buf) < n:
            chunk = self.s.recv(65536)
            if not chunk:
                raise EOFError
            self.buf += chunk
        out, self.buf = self.buf[:n], self.buf[n:]
        return out

    def recv(self, timeout):
        self.s.settimeout(timeout)
        while True:
            b1, b2 = self._read(2)
            op, ln = b1 & 0x0F, b2 & 0x7F
            if ln == 126:
                ln = struct.unpack(">H", self._read(2))[0]
            elif ln == 127:
                ln = struct.unpack(">Q", self._read(8))[0]
            mask = self._read(4) if b2 & 0x80 else None
            data = self._read(ln)
            if mask:
                data = bytes(c ^ mask[i % 4] for i, c in enumerate(data))
            if op == 0x9:
                self._send(0xA, data)
                continue
            if op == 0x8:
                raise EOFError("fermé par la télé")
            if op == 0x1:
                return json.loads(data.decode("utf-8"))

    def _send(self, op, data):
        mask = os.urandom(4)
        n = len(data)
        head = bytes([0x80 | op])
        if n < 126:
            head += bytes([0x80 | n])
        elif n < 65536:
            head += bytes([0x80 | 126]) + struct.pack(">H", n)
        else:
            head += bytes([0x80 | 127]) + struct.pack(">Q", n)
        self.s.sendall(head + mask + bytes(c ^ mask[i % 4] for i, c in enumerate(data)))

    def send(self, obj):
        self._send(0x1, json.dumps(obj).encode())


def redact(msg):
    m = json.loads(json.dumps(msg))
    def walk(o):
        if isinstance(o, dict):
            for k in o:
                if k == "token":
                    o[k] = "<jeton masqué>"
                else:
                    walk(o[k])
        elif isinstance(o, list):
            for x in o:
                walk(x)
    walk(m)
    return m


def open_channel(wait):
    token = open(TOKEN_FILE).read().strip() if os.path.exists(TOKEN_FILE) else None
    name = base64.b64encode(NAME.encode()).decode()
    path = f"/api/v2/channels/samsung.remote.control?name={name}" + (f"&token={token}" if token else "")
    ws = WS(path)
    deadline = time.time() + wait
    while time.time() < deadline:
        try:
            msg = ws.recv(max(1, deadline - time.time()))
        except (socket.timeout, TimeoutError):
            break
        ev = msg.get("event")
        print("<-", json.dumps(redact(msg), ensure_ascii=False)[:400], flush=True)
        if ev == "ms.channel.connect":
            new = (msg.get("data") or {}).get("token")
            if new and new != token:
                fd = os.open(TOKEN_FILE, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
                os.write(fd, new.encode())
                os.close(fd)
                print("jeton enregistré dans", TOKEN_FILE, flush=True)
            return ws
        if ev in ("ms.channel.unauthorized", "ms.channel.timeOut"):
            raise SystemExit("autorisation refusée ou expirée : " + ev)
    raise SystemExit("pas de réponse de la télé (demande non acceptée à temps ?)")


def drain(ws, seconds):
    end = time.time() + seconds
    while time.time() < end:
        try:
            msg = ws.recv(max(0.5, end - time.time()))
        except (socket.timeout, TimeoutError, EOFError):
            break
        print("<-", json.dumps(redact(msg), ensure_ascii=False)[:3000], flush=True)


def main():
    cmd = sys.argv[1] if len(sys.argv) > 1 else "pair"
    ws = open_channel(wait=90 if cmd == "pair" else 20)
    if cmd == "pair":
        print("appairé", flush=True)
    elif cmd == "apps":
        ws.send({"method": "ms.channel.emit", "params": {"event": "ed.installedApp.get", "to": "host"}})
        drain(ws, 8)
    elif cmd == "browser":
        ws.send({"method": "ms.channel.emit", "params": {"event": "ed.apps.launch", "to": "host", "data": {
            "appId": "org.tizen.browser", "action_type": "NATIVE_LAUNCH", "metaTag": sys.argv[2]}}})
        drain(ws, 6)
    elif cmd == "launch":
        data = {"appId": sys.argv[2], "action_type": "DEEP_LINK"}
        if len(sys.argv) > 3:
            data["metaTag"] = sys.argv[3]
        ws.send({"method": "ms.channel.emit", "params": {"event": "ed.apps.launch", "to": "host", "data": data}})
        drain(ws, 6)
    elif cmd == "key":
        for k in sys.argv[2:]:
            ws.send({"method": "ms.remote.control", "params": {"Cmd": "Click", "DataOfCmd": k,
                                                                "Option": "false", "TypeOfRemote": "SendRemoteKey"}})
            time.sleep(0.4)
        drain(ws, 1)


if __name__ == "__main__":
    main()
