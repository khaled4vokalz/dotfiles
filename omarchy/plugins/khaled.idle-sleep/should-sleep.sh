#!/usr/bin/env bash
# Exit 0 when it is safe to put the machine into suspend-then-hibernate on idle.
# Exit 1 (with a short reason on stdout) when an AI coding agent, build, update,
# remote session, or inhibitor is actively working so sleep should be deferred.

set -uo pipefail

# 1. Omarchy Stay-Awake toggle (Super + Ctrl + I)
if [[ -f "$HOME/.local/state/omarchy/indicators/stay-awake" ]]; then
  echo "stay-awake indicator is enabled"
  exit 1
fi

# 2. Machine-level sleep disabled
if command -v omarchy-sleep-disabled >/dev/null 2>&1 && omarchy-sleep-disabled; then
  echo "omarchy-sleep-disabled is active"
  exit 1
fi

# 3. Critical system package / kernel / initramfs / filesystem operations
if busy_pkg=$(pgrep -x "pacman|yay|paru|makepkg|limine-mkinitcpio|mkinitcpio|limine-update|btrfs" 2>/dev/null | head -n 1) && [[ -n "$busy_pkg" ]]; then
  pkg_name=$(ps -p "$busy_pkg" -o comm= 2>/dev/null || echo "system-maint")
  echo "system maintenance running ($pkg_name)"
  exit 1
fi

# 4. Active Omarchy remote desktop session (gliff-server)
if pgrep -u "$UID" -x "gliff-server" >/dev/null 2>&1; then
  echo "remote desktop session active (gliff-server)"
  exit 1
fi

# 5. Explicit systemd block inhibitors on sleep or idle
if command -v systemd-inhibit >/dev/null 2>&1; then
  inhibitor=$(
    systemd-inhibit --list --no-legend --no-pager 2>/dev/null |
      awk '$NF == "block" && ($(NF-1) ~ /(^|:)(sleep|idle)(:|$)/) { print $1; exit }'
  )
  if [[ -n "${inhibitor:-}" ]]; then
    echo "systemd block inhibitor active ($inhibitor)"
    exit 1
  fi
fi

# 6. Active AI coding agents & background tool/CPU activity
python3 - <<'PY'
import glob
import json
import os
import time

home = os.path.expanduser("~")
uid = os.getuid()
now = time.time()

RECENT_WRITE_SEC = 600       # Any agent transcript/DB write within 10 min => active
MID_TURN_MAX_AGE_SEC = 10800 # Check unfinished agent turns up to 3 hours

AGENT_COMMS = {
    "antigravity",
    "agy",
    "claude",
    "codex",
    "opencode",
    "kimi",
    "qwen",
    "pi",
    "omp",
    "hermes",
    "cursor-agent",
}

ACTIVE_TOOL_COMMS = {
    "cargo",
    "rustc",
    "go",
    "gcc",
    "g++",
    "cc1",
    "cc1plus",
    "clang",
    "clang++",
    "make",
    "ninja",
    "cmake",
    "pytest",
    "jest",
    "vitest",
    "playwright",
    "docker",
    "podman",
    "kubectl",
    "terraform",
    "ffmpeg",
    "rsync",
    "git",
}


def read_boot_time():
    try:
        with open("/proc/stat", "r", encoding="utf-8") as f:
            for line in f:
                if line.startswith("btime "):
                    return float(line.split()[1])
    except OSError:
        pass
    return 0.0


BOOT_TIME = read_boot_time()
CLK_TCK = os.sysconf("SC_CLK_TCK") if hasattr(os, "sysconf") else 100


def scan_user_procs():
    procs = {}
    children = {}
    for entry in os.listdir("/proc"):
        if not entry.isdigit():
            continue
        pid = int(entry)
        pdir = f"/proc/{pid}"
        try:
            st = os.stat(pdir)
            if st.st_uid != uid:
                continue
            with open(f"{pdir}/stat", "r", encoding="utf-8", errors="replace") as f:
                raw = f.read()
            rparen = raw.rfind(")")
            comm = raw[raw.find("(") + 1 : rparen]
            fields = raw[rparen + 2 :].split()
            ppid = int(fields[1])
            start_ticks = int(fields[19])
            start_ts = BOOT_TIME + (start_ticks / CLK_TCK) if BOOT_TIME else 0.0
            exe_base = ""
            try:
                exe_base = os.path.basename(os.readlink(f"{pdir}/exe"))
            except OSError:
                pass
            procs[pid] = {
                "comm": comm,
                "exe": exe_base,
                "ppid": ppid,
                "start_ts": start_ts,
            }
            children.setdefault(ppid, []).append(pid)
        except OSError:
            continue
    return procs, children


procs, children = scan_user_procs()

running_agents = {}
for pid, info in procs.items():
    names = {info["comm"], info["exe"]}
    matched = names & AGENT_COMMS
    if matched:
        for name in matched:
            key = "antigravity" if name == "agy" else name
            prev = running_agents.get(key)
            if prev is None or info["start_ts"] < prev["start_ts"]:
                running_agents[key] = {"pid": pid, "start_ts": info["start_ts"]}
            running_agents[key].setdefault("pids", []).append(pid)

# (a) Check if any running coding agent currently has an active build/test/tool descendant
for agent_name, meta in running_agents.items():
    stack = []
    for root_pid in meta.get("pids", []):
        stack.extend(children.get(root_pid, []))
    visited = set()
    while stack:
        cpid = stack.pop()
        if cpid in visited or cpid not in procs:
            continue
        visited.add(cpid)
        cinfo = procs[cpid]
        cnames = {cinfo["comm"], cinfo["exe"]}
        hit = cnames & ACTIVE_TOOL_COMMS
        if hit:
            print(f"agent ({agent_name}) running active tool ({sorted(hit)[0]})")
            raise SystemExit(1)
        stack.extend(children.get(cpid, []))

# (b) Check recent session/transcript/DB activity (< 10 min) across all coding agents
recent_globs = [
    f"{home}/.gemini/antigravity*/brain/*/.system_generated/logs/transcript.jsonl",
    f"{home}/.claude/projects/*/*.jsonl",
    f"{home}/.codex/sessions/*/*/*/*.jsonl",
    f"{home}/.local/share/opencode/opencode.db",
    f"{home}/.local/share/opencode/opencode.db-wal",
    f"{home}/.local/share/opencode/storage/message/*/*.json",
    f"{home}/.kimi-code/sessions/*/*/agents/*/wire.jsonl",
    f"{home}/.qwen/projects/*/chats/*.jsonl",
]

for pattern in recent_globs:
    for path in glob.glob(pattern):
        try:
            mtime = os.path.getmtime(path)
        except OSError:
            continue
        age = now - mtime
        if 0 <= age <= RECENT_WRITE_SEC:
            print(f"recent agent activity ({int(age)}s ago in {os.path.basename(path)})")
            raise SystemExit(1)


def read_last_jsonl(path):
    try:
        with open(path, "rb") as f:
            f.seek(0, os.SEEK_END)
            size = f.tell()
            if size == 0:
                return None
            f.seek(max(0, size - 65536))
            lines = [ln for ln in f.read().splitlines() if ln.strip()]
            if not lines:
                return None
            return json.loads(lines[-1].decode("utf-8", errors="replace"))
    except Exception:
        return None


# (c) Check unfinished turns for running Antigravity (agy) instances (e.g. long command/subagent)
if "antigravity" in running_agents:
    min_start = max(now - MID_TURN_MAX_AGE_SEC, running_agents["antigravity"]["start_ts"] - 5)
    for path in glob.glob(f"{home}/.gemini/antigravity*/brain/*/.system_generated/logs/transcript.jsonl"):
        try:
            mtime = os.path.getmtime(path)
        except OSError:
            continue
        if mtime < min_start:
            continue
        last = read_last_jsonl(path)
        if not isinstance(last, dict):
            continue
        step_type = last.get("type", "")
        status = last.get("status", "")
        has_tools = bool(last.get("tool_calls"))
        turn_idle = (
            (step_type == "PLANNER_RESPONSE" and not has_tools and status in ("DONE", "CANCELED", "ERROR"))
            or step_type == "ERROR_MESSAGE"
            or status in ("CANCELED", "ERROR")
        )
        if not turn_idle:
            print(f"antigravity turn still in progress ({step_type})")
            raise SystemExit(1)

# (d) Check unfinished turns for running Claude Code instances
if "claude" in running_agents:
    min_start = max(now - MID_TURN_MAX_AGE_SEC, running_agents["claude"]["start_ts"] - 5)
    for path in glob.glob(f"{home}/.claude/projects/*/*.jsonl"):
        try:
            mtime = os.path.getmtime(path)
        except OSError:
            continue
        if mtime < min_start:
            continue
        last = read_last_jsonl(path)
        if not isinstance(last, dict):
            continue
        msg = last.get("message") if isinstance(last.get("message"), dict) else {}
        stop_reason = msg.get("stop_reason")
        if last.get("type") == "user" or stop_reason == "tool_use":
            print("claude turn still in progress")
            raise SystemExit(1)


# (e) Sample overall CPU activity over 1 second (catches builds, local LLMs, renders, etc.)
def sample_cpu():
    with open("/proc/stat", "r", encoding="utf-8") as f:
        parts = [int(x) for x in f.readline().split()[1:]]
    idle = parts[3] + (parts[4] if len(parts) > 4 else 0)
    total = sum(parts)
    return idle, total


try:
    idle1, total1 = sample_cpu()
    time.sleep(1.0)
    idle2, total2 = sample_cpu()
    dt = total2 - total1
    if dt > 0:
        busy_pct = 100.0 * (1.0 - ((idle2 - idle1) / dt))
        if busy_pct >= 20.0:
            print(f"system CPU busy ({busy_pct:.1f}%)")
            raise SystemExit(1)
except OSError:
    pass

raise SystemExit(0)
PY
