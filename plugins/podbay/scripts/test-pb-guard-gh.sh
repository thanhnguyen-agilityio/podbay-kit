#!/bin/bash
# Tests of pb-guard's GitHub rules (rule 10, pb-gh-check.py): sample hook payloads, allow (exit 0), block (exit 2) or ask.
# A fake gh is first on PATH and only answers `gh alias list`; nothing reaches GitHub. Names are made up.
# Usage: test-pb-guard-gh.sh   (PB_GUARD=<path> tests another guard, for example the one before a change)
set -u
export HERE; HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
export GUARD="${PB_GUARD:-$HERE/pb-guard.sh}"
D="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$D"' EXIT
export D PB_GUARD_TEST=1 PB_FREE_GB_OVERRIDE=100 PB_SCRATCH_TEST="$D"
mkdir -p "$D/bin" "$D/home"
cat > "$D/bin/gh" <<'FAKE'
#!/bin/bash
[ "$1 $2" = "alias list" ] && printf 'co: pr checkout\nland: pr merge --squash\nmine: pr list --author @me\nshland: !gh pr merge "$1"\n'
exit 0
FAKE
chmod +x "$D/bin/gh"
export PATH="$D/bin:$PATH" HOME="$D/home"
printf '## What\nFix the copy label.\n' > "$D/clean.md"
printf 'token: "%s"\n' "ghp_""abcdefghijklmnopqrstuvwxyz0123" > "$D/secret.md"
printf 'Fixes finding f13.\n' > "$D/private.md"
printf '{"body": "Looks right."}\n' > "$D/clean.json"
python3 -I -c 'import json, sys
s = open(sys.argv[1]).read(); print("{\"body\": \"" + "".join("\\u%04x" % ord(c) for c in s) + "\"}")' "$D/secret.md" > "$D/escaped.json"
export GIT_CONFIG_GLOBAL="$D/gitconfig"; git config --global user.name t; git config --global user.email t@example.com
R="$D/repo"; export R
git init -q -b fix/label "$R"; git -C "$R" commit -q --allow-empty -m x; git -C "$R" tag v1.2.3; git -C "$R" tag nightly
git -C "$R" remote add origin git@example.com:team/app.git
git init -q -b develop "$D/dev"; git -C "$D/dev" commit -q --allow-empty -m x
git init -q -b main "$D/notes"; git -C "$D/notes" commit -q --allow-empty -m x
git -C "$D/notes" remote add origin git@example.com:team/notes.git; export PB_KIT_REPO="$D/notes"
git init -q -b fix/x "$D/follow"; git -C "$D/follow" config push.followTags true
git init -q -b fix/x "$D/upstream"; git -C "$D/upstream" config push.default upstream
git -C "$D/upstream" config branch.fix/x.remote origin; git -C "$D/upstream" config branch.fix/x.merge refs/heads/develop
git init -q -b fix/x "$D/mirror"; git -C "$D/mirror" config remote.origin.mirror true
git -C "$R" config alias.sendall '!git push --tags'; git -C "$R" config alias.pt 'push --tags'

cp "$HERE/test-pb-guard-gh-cases.txt" "$D/cases.txt"
python3 -I - "$D/cases.txt" <<'PY'
# Cases: "<want> | <label> | <command>"; "\n" in a command is a line break, @D@ the scratch folder, @M@ a permission mode.
# @NB@ a no-break space, @SUR@ a lone surrogate. "<want>/<regex>" also checks the message. Run in parallel; the guard starts several programs per case.
import concurrent.futures, json, os, re, subprocess, sys
env, D = os.environ, os.environ["D"]
cases = []
for n, line in enumerate(open(sys.argv[1]), 1):
    line = line.rstrip("\n")
    if not line.strip() or line.startswith("#"): continue
    want, label, cmd = line.split(" | ", 2)
    cases.append((n, want.strip(), label.strip(), cmd.replace("\\n", "\n").replace("@D@", D).replace("@NB@", "\u00a0").replace("@SUR@", "\udc80")))

def run(case):
    n, want, label, cmd = case
    want, _, rx = want.partition("/")
    mode = re.match(r"@M=(\w+)@ ?", cmd)
    payload = {"tool_name": "Bash", "tool_input": {"command": cmd[mode.end():] if mode else cmd}, "cwd": env["R"]}
    if mode: payload["permission_mode"] = mode.group(1)
    r = subprocess.run([env["GUARD"]], input=json.dumps(payload), capture_output=True, text=True)
    got = {0: "allow", 2: "block"}.get(r.returncode, f"exit{r.returncode}")
    if got == "allow" and r.stdout.strip():
        got = "ask" if json.loads(r.stdout)["hookSpecificOutput"]["permissionDecision"] == "ask" else "odd output"
    if got == "block" and not re.search(rx, r.stderr): got = f"block without /{rx}/"
    return got == want, f"{want:5} {label}", got, r.stderr.strip()[:200]

fails = 0
# A guard that fails or runs out of time must stop the call (Claude Code 2.1.295 or later reads onFailure).
hooks = json.load(open(os.path.join(env["HERE"], "../hooks/hooks.json")))["hooks"]["PreToolUse"]
if all(h.get("onFailure") == "block" for e in hooks for h in e["hooks"]): print("ok    hooks.json blocks when the guard fails")
else: fails += 1; print("FAIL  hooks.json: no onFailure block on the guard")
# A guard that cannot read its input or make its scratch folder must stop the call too.
ok_call = json.dumps({"tool_name": "Bash", "tool_input": {"command": "gh pr merge 12"}, "cwd": env["R"]})
early = [("no scratch folder", ok_call, {"TMPDIR": D + "/missing"}), ("input that is not JSON", "{", {}), ("empty input", "", {}),
         ("a command that is a list", json.dumps({"tool_name": "Bash", "tool_input": {"command": ["gh"]}}), {}),
         ("no tool name", json.dumps({"tool_input": {"command": "gh pr merge 12"}}), {}),
         ("no programs on PATH", ok_call, {"PATH": D + "/missing"})]
for label, text, extra in early:
    r = subprocess.run(["/bin/bash", env["GUARD"]], input=text, capture_output=True, text=True, env=dict(env, **extra))
    if r.returncode == 2 and "pb-guard: BLOCKED" in r.stderr: print("ok    early failure:", label)
    else: fails += 1; print(f"FAIL  early failure: {label}: exit {r.returncode}\n        -> {r.stderr.strip()[:200]}")
with concurrent.futures.ThreadPoolExecutor(8) as ex:
    for ok, label, got, err in ex.map(run, cases):
        if ok: print("ok   ", label)
        else:
            fails += 1
            print(f"FAIL  want {label}: got {got}\n        -> {err}")
print(f"passed {len(cases) + 1 + len(early) - fails}, failed {fails}")
sys.exit(1 if fails else 0)
PY
