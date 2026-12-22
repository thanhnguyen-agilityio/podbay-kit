#!/bin/bash
# Runs one isolated review as its own headless claude process on Opus, and saves the report.
# An Agent subagent is not used: CLAUDE_CODE_SUBAGENT_MODEL, when set, moves it to another model.
# Usage: pb-isolated-review.sh <input file> <report file>
#   <input file>: the reviewer's instructions and inputs, and nothing about the author's work.
# Run it from a folder the reviewer may read (the checkout). It can take longer than 10 minutes.
# Exit 0: report saved. 1: report saved, but it was not written by Opus, so it does not count. 2: no report.
set -u
[ $# -eq 2 ] && [ -r "$1" ] || { echo "usage: pb-isolated-review.sh <input file> <report file>" >&2; exit 2; }
[ "$1" -ef "$2" ] && { echo "pb-isolated-review: the input file and the report file are the same" >&2; exit 2; }
rm -f "$2"
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
prompt="$(cat "$1")

In the files you are told to follow, \${CLAUDE_PLUGIN_ROOT} means $root.
The real cargo and rustup homes are: CARGO_HOME=${CARGO_HOME:-$HOME/.cargo} RUSTUP_HOME=${RUSTUP_HOME:-$HOME/.rustup}"
log="$(mktemp)"; trap 'rm -f "$log"' EXIT
# claude keeps the real HOME for its sign-in; the reviewer sets a scratch HOME on cargo commands only.
# No MCP servers, auto memory or role file: the reviewer gets its inputs and nothing else. Hooks (pb-guard) stay on.
env -u CLAUDE_CODE_SUBAGENT_MODEL CLAUDE_CODE_DISABLE_AUTO_MEMORY=1 PB_ROLE_OFF=1 claude -p "$prompt" --model opus --permission-mode auto --permission-prompts none \
  --tools Bash,Read,Grep,Glob --strict-mcp-config --disallowedTools 'mcp__*' --output-format stream-json --verbose < /dev/null > "$log"
rc=$?
python3 -I - "$log" "$2" "$rc" <<'PY'
import json, sys
log, out, rc = sys.argv[1], sys.argv[2], int(sys.argv[3])
models, result = [], None
for line in open(log, encoding="utf-8", errors="replace"):
    try:
        e = json.loads(line)
    except ValueError:
        continue
    if not isinstance(e, dict):
        continue
    if e.get("type") == "assistant" and not e.get("parent_tool_use_id"):
        m = (e.get("message") or {}).get("model")
        if m and m != "<synthetic>" and m not in models:
            models.append(m)
    elif e.get("type") == "result":
        result = e
if rc or not result or result.get("is_error") or not result.get("result"):
    why = (result or {}).get("result") or "claude exit %d, no result" % rc
    print("pb-isolated-review: no report: %s" % str(why)[:500], file=sys.stderr)
    sys.exit(2)
counts = bool(models) and all("opus" in m for m in models)
text = result["result"].rstrip() + "\n\nModel that ran: %s\n" % (", ".join(models) or "unknown")
if not counts:
    text = "**DOES NOT COUNT: the review did not run on Opus.**\n\n" + text
open(out, "w", encoding="utf-8").write(text)
print("pb-isolated-review: report in %s (model: %s)" % (out, ", ".join(models) or "unknown"))
sys.exit(0 if counts else 1)
PY
