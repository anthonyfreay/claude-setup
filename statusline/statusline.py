#!/usr/bin/env python3
import json, os, sys, subprocess, time

D = json.load(sys.stdin)

def g(*path, default=None):
    cur = D
    for p in path:
        if not isinstance(cur, dict) or p not in cur:
            return default
        cur = cur[p]
    return cur if cur is not None else default

R = "\033[0m"; DIM = "\033[2m"
def c(n): return f"\033[38;5;{n}m"
SEP = f"{DIM} | {R}"

# The model hue, shared by the model name and the rate-limit labels so the two
# stay visually tied if it is ever changed.
MODEL_COL = 213

# Each segment is built into its own name and the two lines are composed at the
# bottom. Reordering the status line is then a matter of moving a name between
# the two lists, rather than rethreading appends through the whole file.

# --- model + effort ---
model = g("model", "display_name", default=g("model", "id", default="?"))
effort = (g("effort", "level") or g("model", "effortLevel")
          or g("model", "effort") or g("effortLevel"))
if not effort:
    try:
        s = json.load(open(os.path.expanduser("~/.claude/settings.json")))
        mid = g("model", "id", default="")
        effort = s.get("modelSettings", {}).get(mid, {}).get("effortLevel")
    except Exception:
        pass
model_part = f"{c(MODEL_COL)}{model}{R}"
if effort:
    model_part += f"{c(139)}:{effort}{R}"

# --- git ---
cwd = g("workspace", "current_dir", default=os.getcwd())

def git(*a):
    try:
        return subprocess.run(["git", "-C", cwd, *a], capture_output=True,
                              text=True, timeout=1).stdout.strip()
    except Exception:
        return ""

git_part = None
branch = git("rev-parse", "--abbrev-ref", "HEAD")
if branch:
    n = len([l for l in git("status", "--porcelain").splitlines() if l])
    flag = f"{c(214)}*{n}{R}" if n else f"{c(78)}✓{R}"
    arrows = ""
    ab = git("rev-list", "--left-right", "--count", "@{upstream}...HEAD")
    if ab and len(ab.split()) == 2:
        beh, ahd = ab.split()
        if ahd != "0": arrows += f"{c(78)}↑{ahd}{R}"
        if beh != "0": arrows += f"{c(203)}↓{beh}{R}"
    git_part = f"{c(178)}⎇ {branch}{R} {flag}{arrows}"

# --- context ---
#
# Claude Code sends this under `context_window`, not `context`. Reading the
# wrong key meant falling through to a transcript scan and a hardcoded 200000
# denominator, which read 103% once the conversation passed 200k on a 1M-token
# model. `used_percentage` is precomputed, so prefer it and derive only as a
# fallback.
pct = g("context_window", "used_percentage")
used = g("context_window", "total_input_tokens")
limit = g("context_window", "context_window_size")

if pct is None and used and limit:
    pct = 100.0 * used / limit

# Older builds sent none of the above: fall back to the last usage record in
# the transcript, which is the whole prompt replayed for that request.
if pct is None:
    tp = D.get("transcript_path")
    if tp and os.path.exists(tp):
        try:
            with open(tp) as f:
                for line in f:
                    try: e = json.loads(line)
                    except Exception: continue
                    u = (e.get("message") or {}).get("usage")
                    if u:
                        used = (u.get("input_tokens", 0)
                                + u.get("cache_read_input_tokens", 0)
                                + u.get("cache_creation_input_tokens", 0))
        except Exception:
            pass
    if used and limit:
        pct = 100.0 * used / limit

context_part = None
if pct is not None:
    col = 78 if pct < 50 else (214 if pct < 80 else 203)
    # Clamp the bar so an over-budget session cannot render wider than 8 cells.
    filled = max(0, min(8, int(pct / 12.5)))
    bar = "█" * filled + "░" * (8 - filled)
    label = f"{used // 1000}k" if used else ""
    context_part = f"{c(col)}{bar} {pct:.0f}%{R} {DIM}{label}{R}".rstrip()

# --- session cost ---
cost = g("cost", "total_cost_usd")
cost_part = f"{c(108)}${cost:.2f}{R}" if cost is not None else None

# --- rate limits ---
#
# Both windows are reported as a used percentage plus an absolute epoch reset.
# The percentage alone is not actionable -- 41% matters very differently with
# an hour left than with six days -- so each carries its time to reset.
def eta(ts):
    if not ts:
        return ""
    left = int(ts - time.time())
    if left <= 0:
        return "now"
    mins, hours = left // 60 % 60, left // 3600
    if hours >= 24:
        return f"{hours // 24}d{hours % 24}h"
    return f"{hours}h{mins:02d}m" if hours else f"{mins}m"

# The label names the window and never changes, so it carries the model hue and
# reads as a quiet heading. Only the percentage takes the threshold colour,
# which keeps the one part that actually moves as the thing your eye is drawn
# to.
def limit_part(key, label):
    p = g("rate_limits", key, "used_percentage")
    if p is None:
        return None
    col = 78 if p < 50 else (214 if p < 80 else 203)
    out = f"{c(MODEL_COL)}{label}{R} {c(col)}{p}%{R}"
    left = eta(g("rate_limits", key, "resets_at"))
    if left:
        out += f"{DIM}·{left}{R}"
    return out

limits = [x for x in (limit_part("five_hour", "5h"),
                      limit_part("seven_day", "7d")) if x]
limits_part = f"{DIM} {R}".join(limits) if limits else None

# --- clock ---
clock_part = f"{DIM}{time.strftime('%H:%M')}{R}"

# --- pwd (last on its line: it grows as you cd) ---
home = os.path.expanduser("~")
disp = "~" + cwd[len(home):] if cwd.startswith(home) else cwd
pwd_part = f"{c(39)}{disp}{R}"

# --- compose ---
#
# Line 1 is where and when you are; line 2 is what Claude is doing. A line with
# nothing in it is dropped rather than printed blank.
line1 = [clock_part, git_part, pwd_part]
line2 = [model_part, context_part, cost_part, limits_part]

for line in (line1, line2):
    segments = [s for s in line if s]
    if segments:
        print(SEP.join(segments))
