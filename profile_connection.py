"""One optional, read-only connection review. Input and results travel over pipes."""

import http.client
import ipaddress
import json
import os
from pathlib import Path
import re
import signal
import sys
import tempfile
import time
import unicodedata

CACHE = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache") / "spacedragon.littlesnitch" / "hagezi.txt"
FEED_ROOT = "/gh/hagezi/dns-blocklists@latest/"
LIMIT = 12 * 1024 * 1024
MAX_AGE = 48 * 3600
HOST = re.compile(r"(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z](?:[a-z0-9-]{0,61}[a-z0-9])?")
MODEL = re.compile(r"[a-zA-Z0-9][a-zA-Z0-9_.-]{0,63}(?::[a-zA-Z0-9][a-zA-Z0-9_.-]{0,30})?")
ERRORS = (OSError, http.client.HTTPException, ValueError, TypeError, KeyError, AttributeError, RecursionError)


def read_body(response, limit):
    if response.status != 200:
        raise ValueError("non-200 response")
    expected = response.length
    data = response.read(limit + 1)
    if len(data) > limit or expected is not None and len(data) != expected:
        raise ValueError("oversized or incomplete response")
    return data


def download(path, validate):
    # The two URLs are fixed. Never send observed indicators to a provider.
    conn = http.client.HTTPSConnection("cdn.jsdelivr.net", timeout=12)
    try:
        conn.request("GET", FEED_ROOT + path)
        data = read_body(conn.getresponse(), LIMIT)
    finally:
        conn.close()
    if data.count(b"\n") > 350_000:
        raise ValueError("too many entries")
    lines = [s.lower() for s in data.decode("utf-8").splitlines() if s and not s.startswith("#")]
    entries = [s for s in lines if len(s) <= 253 and validate(s)]
    if len(entries) < 1000 or len(entries) < len(lines) * 0.99:
        raise ValueError("incomplete or unexpected list")
    return "\n".join(entries) + "\n"


def refresh():
    domains = download("wildcard/tif.mini-onlydomains.txt", HOST.fullmatch)
    addresses = download("ips/tif.txt", ipaddress.IPv4Address)
    if len(domains) + len(addresses) > LIMIT:
        raise ValueError("combined list too large")
    CACHE.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    with tempfile.NamedTemporaryFile(dir=CACHE.parent, delete=False) as tmp:
        path = Path(tmp.name)
        try:
            tmp.write((domains + addresses).encode("ascii"))
            tmp.flush()
            path.replace(CACHE)
        finally:
            path.unlink(missing_ok=True)


def lists():
    try:
        with CACHE.open("rb") as source:
            stamp = int(os.fstat(source.fileno()).st_mtime)
            if not 0 <= time.time() - stamp <= MAX_AGE:
                return {"state": "expired", "stamp": stamp}, set()
            data = source.read(LIMIT + 1)
        if not data or len(data) > LIMIT or data.count(b"\n") > 700_000:
            raise ValueError("invalid cache")
        entries = set(data.decode("ascii").splitlines())
        return {"state": "ready", "stamp": stamp}, entries
    except (OSError, ValueError):
        return {"state": "missing"}, set()


def listed(name, entries):
    if not name or not entries:
        return False
    if not HOST.fullmatch(name):
        return name in entries
    # Check whole DNS labels, including listed parents.
    labels = name.split(".")
    return any(".".join(labels[i:]) in entries for i in range(len(labels) - 1))


def reputation(value, entries):
    if not value:
        return "absent"
    if not entries:
        return "unavailable"
    return "listed" if listed(value, entries) else "no match"


def evidence(request, entries):
    dns = request.get("dns") or ""
    if dns and (len(dns) > 253 or not HOST.fullmatch(dns)):
        raise ValueError("invalid domain")
    ip = ipaddress.ip_address(request["ip"]) if request.get("ip") else None
    if isinstance(ip, ipaddress.IPv6Address) and ip.ipv4_mapped:
        ip = ip.ipv4_mapped
    if not dns and not ip:
        raise ValueError("no destination")
    # Only these categorical observations can enter model context.
    return {
        "domain": reputation(dns, entries),
        "ip": "IPv6 unsupported" if ip and ip.version == 6 else reputation(str(ip) if ip else "", entries),
        "punycode": any(label.startswith("xn--") for label in dns.split(".")),
        "public_ip": bool(ip and ip.is_global and not ip.is_multicast),
        "direction": {1: "outgoing", 2: "incoming"}.get(request.get("direction"), "unknown"),
        "recently_blocked": request.get("blocked") is True,
        "recently_allowed": request.get("allowed") is True,
    }


def ollama(path, payload):
    # Direct loopback HTTP, without environment proxies, redirects or model pulls.
    conn = http.client.HTTPConnection("127.0.0.1", 11434, timeout=25)
    try:
        conn.request("POST", path, json.dumps(payload), {"Content-Type": "application/json"})
        return json.loads(read_body(conn.getresponse(), 256 * 1024))
    finally:
        conn.close()


def check_model(model):
    if not MODEL.fullmatch(model) or "cloud" in model.lower():
        raise ValueError("invalid local model")
    info = ollama("/api/show", {"model": model})
    if (info.get("remote_host") or info.get("remote_model") or
            info.get("details", {}).get("format") != "gguf" or
            not isinstance(info.get("capabilities"), list) or
            "tools" not in info.get("capabilities", [])):
        raise ValueError("expected a local tool-capable GGUF model")


TOOL = {
    "type": "function",
    "function": {
        "name": "check_destination",
        "description": "Look up the selected peer in local HaGeZi domain and IPv4 lists and get recent firewall observations.",
        "parameters": {"type": "object", "properties": {}, "required": [], "additionalProperties": False},
    },
}
FORMAT = {
    "type": "object",
    "properties": {"review": {"type": "boolean"}, "explanation": {"type": "string", "maxLength": 240}},
    "required": ["review", "explanation"],
    "additionalProperties": False,
}


def assess(model, facts):
    check_model(model)
    messages = [
        {"role": "system", "content": "You advise a firewall user. Only use tool evidence. A missing match does not prove safety. "
         "Punycode, a public IP or a blocked attempt alone does not prove abuse. Never give commands, links or rule changes."},
        {"role": "user", "content": "Call check_destination once with no arguments to review this connection."},
    ]

    def chat(**options):
        response = ollama("/api/chat", {
            "model": model, "messages": messages, "stream": False, "think": False,
            "options": {"temperature": 0, "num_predict": 160}, **options,
        })
        if response.get("done") is not True:
            raise ValueError("incomplete response")
        return response["message"]

    # The model cannot choose a target, fetch a URL or send a firewall action.
    # Return the same local lookup already used for the independent UI warning.
    calls = chat(tools=[TOOL]).get("tool_calls")
    if not isinstance(calls, list) or len(calls) != 1:
        raise ValueError("expected one tool call")
    fn = calls[0]["function"]
    if fn["name"] != "check_destination" or fn["arguments"] != {}:
        raise ValueError("invalid tool call")
    messages.extend([
        {"role": "assistant", "content": "", "tool_calls": [{"function": {"name": fn["name"], "arguments": {}}}]},
        {"role": "tool", "tool_name": fn["name"], "content": json.dumps(facts)},
        {"role": "user", "content": "Set review true for a potential issue. Explain what warrants attention or what evidence "
         "is missing in one short sentence. Return JSON with review and explanation."},
    ])
    reply = chat(format=FORMAT)
    result = json.loads(reply["content"])
    text = result["explanation"]
    if (reply.get("tool_calls") or type(result["review"]) is not bool or not isinstance(text, str)
            or not text.strip() or len(text) > 240 or any(unicodedata.category(c)[0] == "C" for c in text)):
        raise ValueError("invalid assessment")
    return {"review": result["review"], "explanation": " ".join(text.split())}


def emit(**result):
    print(json.dumps(result), flush=True)


def run(request):
    action = request["action"]
    if action == "test":
        check_model(request["model"])
        emit(connected=True)
        return
    if action == "refresh":
        refresh()
    status, entries = lists()
    if action in ("status", "refresh"):
        emit(**status)
    elif action == "rows":
        emit(**status, matches=[name for name in request["names"][:128] if listed(name, entries)])
    elif action == "inspect":
        facts = evidence(request, entries)
        emit(**status, facts=facts)
        if request.get("model"):
            try:
                emit(**assess(request["model"], facts))
            except ERRORS:
                emit(modelError=True)


if __name__ == "__main__":
    signal.alarm(55)
    try:
        line = sys.stdin.buffer.readline(16385)
        if len(line) <= 16384:
            run(json.loads(line))
    except ERRORS:
        # Never log connection details, replies or server errors.
        emit(error=True)
