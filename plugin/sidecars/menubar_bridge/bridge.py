#!/usr/bin/env python3
"""Official Antigravity plugin sidecar that publishes live desktop hub metadata
and running-conversation telemetry for AntigravityBar.app."""

import json
import os
import signal
import sys
import time
import urllib.request

HOME = os.path.expanduser("~")
AGY_ROOT = os.path.join(HOME, ".gemini", "antigravity")
OUT_DIR = os.path.join(AGY_ROOT, "plugin_data", "antigravity-menubar")
OUT_FILE = os.path.join(OUT_DIR, "status.json")
TMP_FILE = os.path.join(OUT_DIR, "status.json.tmp")

running = True


def handle_signal(_signum, _frame):
    global running
    running = False


signal.signal(signal.SIGTERM, handle_signal)
signal.signal(signal.SIGINT, handle_signal)


def discover_hub():
    addr = os.environ.get("ANTIGRAVITY_LS_ADDRESS", "").strip()
    token = os.environ.get("ANTIGRAVITY_CSRF_TOKEN", "").strip()
    https_port = 0
    pid = 0

    if addr and ":" in addr:
        http_port = addr.rsplit(":", 1)[-1]
        hub_file = os.path.join(AGY_ROOT, "daemon", f"hub_{http_port}.json")
        if os.path.isfile(hub_file):
            try:
                with open(hub_file, "r", encoding="utf-8") as f:
                    hub = json.load(f)
                https_port = int(hub.get("httpsPort") or 0)
                pid = int(hub.get("pid") or 0)
                if not token:
                    token = str(hub.get("csrfToken") or "")
            except Exception:
                pass
    return addr, https_port, token, pid


def query_running_conversations(addr, token):
    if not addr or not token:
        return [], False
    url = f"http://{addr}/product.v1.ConversationService/ListConversations"
    payload = json.dumps({"pageSize": 25, "includeArchived": False}).encode("utf-8")
    req = urllib.request.Request(
        url,
        data=payload,
        method="POST",
        headers={
            "Content-Type": "application/json",
            "Connect-Protocol-Version": "1",
            "x-antigravity-csrf-token": token,
            "x-codeium-csrf-token": token,
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=2.0) as resp:
            data = json.loads(resp.read().decode("utf-8"))
        convs = data.get("conversations") or []
        active = []
        for c in convs:
            state = c.get("state") or {}
            if state.get("runState") == "RUN_STATE_RUNNING":
                ann = c.get("annotations") or {}
                title = ann.get("title") or state.get("summary") or "运行中对话"
                active.append({"id": c.get("id", ""), "title": title})
        return active, True
    except Exception:
        return [], False


def write_status(payload):
    os.makedirs(OUT_DIR, exist_ok=True)
    with open(TMP_FILE, "w", encoding="utf-8") as f:
        json.dump(payload, f, ensure_ascii=False)
    os.replace(TMP_FILE, OUT_FILE)


def main():
    while running:
        addr, https_port, token, pid = discover_hub()
        active, reachable = query_running_conversations(addr, token)
        status = {
            "httpAddress": addr,
            "httpsPort": https_port,
            "csrfToken": token,
            "hubPid": pid,
            "reachable": reachable,
            "runningCount": len(active),
            "runningConversations": active,
            "timestamp": time.time(),
        }
        try:
            write_status(status)
        except Exception:
            pass
        time.sleep(1.2)


if __name__ == "__main__":
    main()
