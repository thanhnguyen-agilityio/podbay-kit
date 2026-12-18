#!/usr/bin/env bash
# Runs inside the pb-ci container, in /src (read-only checkout of the crates/ workspace). Prints one "PBCI" line per step.
# PBCI_SRC and PBCI_TARGET_DIR (defaults /src and /target) exist so test-pb-ci.sh can run this without Docker.
set -u
# entry.sh runs this as pbci. Outside test mode (no PBCI_SRC), refuse root: Pod Bay's tests must not run as root.
if [ -z "${PBCI_SRC:-}" ] && [ "$(id -u)" = 0 ]; then echo "PBCI setup fail 0 inner-as-root"; exit 1; fi
SRC="${PBCI_SRC:-/src}"; TGT="${PBCI_TARGET_DIR:-/target}"
fails=0
step() { # step <name> <command...>; logs PBCI <name> <pass|fail> <seconds>
  local name="$1"; shift
  local t0=$SECONDS
  echo "=== $name: $*"
  if "$@"; then echo "PBCI $name pass $((SECONDS - t0))"; else echo "PBCI $name fail $((SECONDS - t0))"; fails=$((fails + 1)); fi
}

echo "PBCI-HEAD sha=${PBCI_SHA:-unknown} checkout=${PBCI_CHECKOUT:-unknown} target=${PBCI_TARGET:-unknown}"
head=$(git -C "$SRC" rev-parse HEAD 2>/dev/null || echo unknown)
if [ "${PBCI_SHA:-}" != "" ] && [ "$head" != "$PBCI_SHA" ]; then echo "PBCI build fail 0 head-moved:$head"; exit 1; fi
# One run at a time on the shared target volume: a second run waits for the first (up to 30 min).
exec 9>"$TGT/.pbci-lock"
if ! flock -n 9; then
  echo "=== lock: another pb-ci run is using the shared target volume; waiting up to 30 min"
  if ! flock -w 1800 9; then echo "PBCI build fail 0 locked:another-pb-ci-run-still-running"; exit 1; fi
fi
# pkg <Cargo.toml>: the [package] name. ws_names: every workspace crate's package name and every tests/*.rs name.
CI="$(cd "$(dirname "$0")" && pwd)"
. "$CI/scope.sh"
pkg() { pkg_name "$1"; }
ws_names() {
  local m t
  for m in "$SRC"/crates/*/Cargo.toml; do [ -e "$m" ] && pkg "$m"; done
  for t in "$SRC"/crates/*/tests/*.rs; do [ -e "$t" ] && { t="${t##*/}"; echo "${t%.rs}"; }; done
}
stamp="$TGT/.pbci-last"; now="${PBCI_CHECKOUT:-?} ${PBCI_SHA:-?}"
if [ "$(cat "$stamp" 2>/dev/null)" != "$now" ]; then
  echo "=== cache: last build was '$(cat "$stamp" 2>/dev/null || echo none)'; removing every podbay crate, its binaries and test binaries"
  rm -f "$stamp"
  # Every crate of the workspace is a path crate and cargo decides rebuilds by file mtime, which differs per
  # checkout: remove them all (podbay-*, their libs, the mesh and smoke test binaries), never the other crates.
  d="$TGT/debug"
  rm -rf "$d"/podbay* "$d"/deps/podbay* "$d"/deps/libpodbay* "$d"/deps/mesh-* "$d"/deps/smoke-* \
    "$d"/deps/clone_https-* "$d"/deps/access-* "$d"/deps/design_system-* \
    "$d"/.fingerprint/podbay* "$d"/.fingerprint/mesh-* "$d"/.fingerprint/smoke-* "$d"/build/podbay* \
    "$d"/.fingerprint/clone_https-* "$d"/.fingerprint/access-* "$d"/.fingerprint/design_system-* \
    "$d"/incremental/podbay* "$d"/incremental/mesh-* "$d"/incremental/smoke-* \
    "$d"/incremental/clone_https-* "$d"/incremental/access-* "$d"/incremental/design_system-*
  # Every workspace crate (also one without the podbay- prefix) and every crates/*/tests/*.rs binary, by exact name:
  # deps and incremental use the name with _ for -, .fingerprint and build the name and a 16-hex hash. A dependency
  # whose name only starts the same way is kept.
  for x in $(ws_names); do
    u="${x//-/_}"
    rm -rf "$d"/deps/"$u"-* "$d"/deps/lib"$u"-* "$d"/incremental/"$u"-*
    for f in "$d"/.fingerprint/"$x"-* "$d"/build/"$x"-*; do
      [[ "${f##*/}" =~ ^${x}-[0-9a-f]{16}$ ]] && rm -rf "$f"
    done
  done
fi

BASE="${PBCI_BASE:-}"
if [ -n "$BASE" ] && ! git -C "$SRC" cat-file -e "$BASE^{commit}" 2>/dev/null; then BASE=""; fi
CHANGED=""; [ -n "$BASE" ] && CHANGED="$(changed_files "$SRC" "$BASE")"
if [ "${PBCI_FULL:-0}" = 1 ]; then RUN=full:forced
elif [ -z "$BASE" ]; then RUN=full:no-base
elif [ -z "$CHANGED" ]; then RUN=full:no-change
else
  meta="$(mktemp)"
  if cargo metadata --format-version 1 --locked --no-deps >"$meta" 2>/dev/null; then RUN="$(printf '%s\n' "$CHANGED" | PBCI_DIRECT="${PBCI_SCOPED:-0}" affected "$meta")"; else RUN=full:no-metadata; fi
  rm -f "$meta"; [ -n "$RUN" ] || RUN=full:no-crates
fi
case "$RUN" in full:*) PKGS=""; run_note="$RUN" ;; *) PKGS="$RUN"; run_note="crates:$(printf '%s' "$PKGS" | paste -sd+ -)" ;; esac
in_pkgs() { [ -z "$PKGS" ] || printf '%s\n' "$PKGS" | grep -qxF "$1"; }
scoped=0; [ "${PBCI_SCOPED:-0}" = 1 ] && [ "${PBCI_FULL:-0}" != 1 ] && { scoped=1; run_note+=",mode=scoped"; }
if [ -n "$BASE" ]; then echo "PBCI scope info 0 base=${BASE:0:12},files=$(printf '%s' "$CHANGED" | grep -c .),run=$run_note"
else echo "PBCI scope info 0 base=none,run=$run_note"; fi

days() {
  local y=$((10#${1:0:4})) m=$((10#${1:5:2})) d=$((10#${1:8:2})) era yoe doy
  [ "$m" -le 2 ] && y=$((y - 1))
  era=$((y / 400)); yoe=$((y - era * 400)); doy=$(( (153 * ((m + 9) % 12) + 2) / 5 + d - 1 ))
  echo $(( era * 146097 + yoe * 365 + yoe / 4 - yoe / 100 + doy ))
}
TODAY="${PBCI_TODAY:-$(date -u +%F)}"
QFILE="$SRC/.config/pb-ci-quarantine.txt"; QACTIVE=""; QPASS=""
re_date='^[0-9]{4}-[0-9]{2}-[0-9]{2}$'; re_ticket='^([A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)*)?#[0-9]+$'
qn=0; qbad=""; qold=""; qlong=""; ln=0
if [ -f "$QFILE" ]; then
  while IFS= read -r line || [ -n "$line" ]; do
    ln=$((ln + 1))
    case "$line" in ''|'#'*) continue ;; esac
    read -r e o t b x extra <<< "$line"
    if ! [[ $e =~ $re_date ]] || ! [[ $t =~ $re_ticket ]] || [ -z "$o" ] || [ -z "${x:-}" ] || [ -n "${extra:-}" ]; then qbad+="${qbad:+,}$ln"; continue; fi
    qn=$((qn + 1))
    if [[ "$e" < "$TODAY" ]]; then qold+="${qold:++}$b:$x"
    elif [ $(( $(days "$e") - $(days "$TODAY") )) -gt 14 ]; then qlong+="${qlong:++}$b:$x"
    else QACTIVE+="$b $x"$'\n'; fi
  done < "$QFILE"
fi
qnote=""
[ -n "$qbad" ] && qnote+="${qnote:+,}bad-line=$qbad"
[ -n "$qold" ] && qnote+="${qnote:+,}expired=$qold"
[ -n "$qlong" ] && qnote+="${qnote:+,}too-long=$qlong"
if [ -n "$qnote" ]; then
  echo "=== quarantine: $QFILE needs '<expires YYYY-MM-DD> <owner> <ticket #N> <binary id> <test>' per line, expiring today or within 14 days; remove or renew the entries named"
  echo "PBCI quarantine fail 0 $qnote"; fails=$((fails + 1))
else echo "PBCI quarantine pass 0 entries=$qn"; fi

if [ -z "$BASE" ]; then echo "PBCI waits skipped 0 reason=no-base"
else
  AFILE="$SRC/.config/pb-ci-allow-wait.txt"; AACTIVE=""; abad=""; ln=0
  if [ -f "$AFILE" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      ln=$((ln + 1))
      case "$line" in ''|'#'*) continue ;; esac
      read -r e f fn reason <<< "$line"
      if ! [[ $e =~ $re_date ]] || [ -z "${reason:-}" ]; then abad+="${abad:+,}$ln"; continue; fi
      [[ "$e" < "$TODAY" ]] || AACTIVE+="$f $fn"$'\n'
    done < "$AFILE"
  fi
  w=""; wn=0; wa=0; wp=0
  while IFS= read -r l; do
    [ -n "$l" ] || continue
    f="${l%%:*}"; n="${l#*:}"; n="${n%%:*}"
    case "$l" in *": polling: "*) wp=$((wp + 1)); continue ;; esac
    if printf '%s' "$AACTIVE" | grep -qxF "$f $(fn_at "$SRC/$f" "$n")"; then wa=$((wa + 1)); else w+="$l"$'\n'; wn=$((wn + 1)); fi
  done < <(added_waits "$SRC" "$BASE")
  wnote="added=$wn${abad:+,bad-allow-line=$abad}$( [ "$wp" -gt 0 ] && echo ",polling=$wp")"
  if [ "$wn" -gt 0 ] || [ -n "$abad" ]; then
    echo "=== waits: new sleeps, wall-clock asserts or fixed frame loops in test code; wait on a condition in a while or loop (polling), the test clock or step_until, or list the wait in $AFILE as '<expires YYYY-MM-DD> <file> <fn> <reason>'"
    printf '%s' "$w"; echo "PBCI waits fail 0 $wnote"; fails=$((fails + 1))
  else echo "PBCI waits pass 0 added=0$( [ "$wa" -gt 0 ] && echo ",allowed=$wa")$( [ "$wp" -gt 0 ] && echo ",polling=$wp")"; fi
fi

step build cargo build --locked
echo "$now" > "$stamp"
step clippy cargo clippy --locked --workspace --all-targets -- -D warnings

nx_failed() {
  awk '/^ *Summary \[/ { s=1; next }
    s && /^ *[A-Z][A-Z0-9-]*( [0-9]+\/[0-9]+)? +\[/ {
      if ($1 ~ /^(PASS|SKIP|FLAKY|SLOW|LEAK|TRY|RETRY|START)$/) next
      print $1, $(NF-1), $NF }'
}
nx() {
  local name="$1"; shift
  local t0=$SECONDS out crc failed st b x rest="" qp=0 note="" crashed=""
  local run="nextest run --locked --no-fail-fast --no-tests=${NOTESTS:-fail} --final-status-level fail"
  local -a filt=(); [ -n "${NXFILTER:-}" ] && filt=(-E "$NXFILTER")
  echo "=== $name: cargo $run $* ${NXFILTER:+-E $NXFILTER}"
  out=$(cargo $run "$@" ${filt[@]+"${filt[@]}"} 2>&1 </dev/null); crc=$?; echo "$out"
  failed="$(printf '%s\n' "$out" | nx_failed)"
  while read -r st b x; do
    [ -n "${x:-}" ] || continue
    echo "=== failed: $b $x ($st)"
    if printf '%s' "$QACTIVE" | grep -qxF "$b $x"; then
      echo "=== quarantine: $b $x is listed; its one retry:"
      if cargo $run "$@" -E "binary_id(=$b) & test(=$x)" </dev/null 2>&1; then qp=$((qp + 1)); QPASS+="${QPASS:++}$b:$x"; continue; fi
    fi
    case "$st" in SIG*|ABORT) crashed=1 ;; esac
    rest+="$b $x"$'\n'
  done <<< "$failed"
  [ -z "$failed" ] && [ "$crc" != 0 ] && crashed=1
  [ -n "$crashed" ] && note="crashed"
  local sum ran skip
  sum="$(printf '%s\n' "$out" | grep -E '^ *Summary \[' | tail -1)"
  ran="$(printf '%s' "$sum" | sed -nE 's/.*\] +([0-9]+) tests? run.*/\1/p')"
  skip="$(printf '%s' "$sum" | sed -nE 's/.* ([0-9]+) skipped.*/\1/p')"
  [ -z "$crashed" ] && [ -z "$rest" ] && note="tests=${ran:-0}$( [ "${skip:-0}" -gt 0 ] && echo ",skipped=$skip")"
  [ "$qp" -gt 0 ] && note+="${note:+,}quarantined-pass=$qp"
  if [ -n "$rest" ] || [ -n "$crashed" ]; then echo "PBCI $name fail $((SECONDS - t0))${note:+ $note}"; fails=$((fails + 1))
  elif [ "${NOTESTS:-fail}" = warn ] && [ "$crc" = 0 ] && [ "${ran:-0}" = 0 ]; then echo "PBCI $name skipped $((SECONDS - t0)) reason=no-tests"
  elif [ -z "$sum" ]; then echo "PBCI $name fail $((SECONDS - t0)) no-test-result"; fails=$((fails + 1))
  else echo "PBCI $name pass $((SECONDS - t0)) $note"; fi
}

ct_failed() { awk '/^failures:$/ { buf=""; s=1; next } s && /^test result/ { out=out buf; s=0; next } s { buf=buf $0 "\n" } END { printf "%s", out }' | grep -E '^    [A-Za-z_:0-9]+$' | sed 's/^ *//' | sort -u; }
ct() {
  local name="$1" bin="$2"; shift 2
  local t0=$SECONDS out crc failed x rest="" qp=0 note="" crashed="" ran ign
  echo "=== $name: cargo test --locked $*"
  out=$(cargo test --locked "$@" 2>&1 </dev/null); crc=$?; echo "$out"
  failed="$(printf '%s\n' "$out" | ct_failed)"
  for x in $failed; do
    echo "=== failed: $bin $x"
    if printf '%s' "$QACTIVE" | grep -qxF "$bin $x"; then
      echo "=== quarantine: $bin $x is listed; its one retry:"
      if cargo test --locked "$@" -- --exact "$x" </dev/null 2>&1; then qp=$((qp + 1)); QPASS+="${QPASS:++}$bin:$x"; continue; fi
    fi
    rest+="$bin $x"$'\n'
  done
  if printf '%s\n' "$out" | grep -q '(signal: ' || { [ "$crc" != 0 ] && [ -z "$failed" ]; }; then crashed=1; fi
  ran="$(printf '%s\n' "$out" | sed -nE 's/^test result: [A-Za-z]+\. ([0-9]+) passed; ([0-9]+) failed;.*/\1 \2/p' | awk '{n+=$1+$2} END {print n+0}')"
  ign="$(printf '%s\n' "$out" | sed -nE 's/^test result: .* ([0-9]+) ignored;.*/\1/p' | awk '{n+=$1} END {print n+0}')"
  if [ -n "$crashed" ]; then note="crashed"; elif [ -z "$rest" ]; then note="tests=$ran$( [ "$ign" -gt 0 ] && echo ",ignored=$ign")"; fi
  [ "$qp" -gt 0 ] && note+="${note:+,}quarantined-pass=$qp"
  if [ -n "$rest" ] || [ -n "$crashed" ]; then echo "PBCI $name fail $((SECONDS - t0))${note:+ $note}"; fails=$((fails + 1))
  elif ! printf '%s\n' "$out" | grep -q '^test result: '; then echo "PBCI $name fail $((SECONDS - t0)) no-test-result"; fails=$((fails + 1))
  elif [ "$ran" = 0 ]; then echo "PBCI $name skipped $((SECONDS - t0)) reason=no-tests"
  else echo "PBCI $name pass $((SECONDS - t0)) $note"; fi
}

if [ -z "$PKGS" ]; then nx test --workspace --lib --bins
else NOTESTS=warn NXFILTER="$(printf '%s\n' "$PKGS" | sed 's/.*/package(=&)/' | paste -sd'|' - | sed 's/|/ | /g')" nx test --workspace --lib --bins; fi
if [ "$scoped" = 1 ]; then echo "PBCI smoke skipped 0 reason=scoped"
elif in_pkgs podbay-bin; then nx smoke -p podbay-bin --test smoke; else echo "PBCI smoke skipped 0 reason=crate-unchanged"; fi
for t in "$SRC"/crates/*/tests/*.rs; do
  [ -e "$t" ] || continue
  case "$t" in "$SRC"/crates/bin/tests/smoke.rs|"$SRC"/crates/cli/tests/mesh.rs) continue ;; esac
  n="${t##*/}"; n="${n%.rs}"; dir="${t%/tests/*}"; p="$(pkg "$dir/Cargo.toml")"
  if [ -z "$p" ]; then echo "PBCI $(printf '%s' "$n" | tr _ -) fail 0 no-package-name"; fails=$((fails + 1)); continue; fi
  if in_pkgs "$p"; then NOTESTS=warn nx "$(printf '%s' "$n" | tr _ -)" -p "$p" --test "$n"; else echo "PBCI $(printf '%s' "$n" | tr _ -) skipped 0 reason=crate-unchanged"; fi
done

mesh_ran=0
if [ "$scoped" = 1 ]; then echo "PBCI mesh skipped 0 reason=scoped"
elif [ "${SKIP_MESH:-0}" = 1 ]; then echo "PBCI mesh skipped 0 reason=--skip-mesh"
elif ! command -v tmux >/dev/null; then echo "PBCI mesh skipped 0 reason=no-tmux"
else
  mc=run
  [ "${PBCI_MESH:-0}" = 1 ] || [ -z "$PKGS" ] || mc="$(printf '%s\n' "$CHANGED" | mesh_change "$SRC" "$BASE" "$CI/mesh-paths.txt")"
  case "$mc" in
    run) ct mesh podbay-cli::mesh -p podbay-cli --test mesh; mesh_ran=1 ;;
    tests-only) echo "PBCI mesh skipped 0 reason=network-tests-only" ;;
    *) echo "PBCI mesh skipped 0 reason=no-network-change" ;;
  esac
fi

LOAD_PIDS=""
stop_load() { [ -n "$LOAD_PIDS" ] && { kill $LOAD_PIDS 2>/dev/null; wait $LOAD_PIDS 2>/dev/null; }; LOAD_PIDS=""; }
trap stop_load EXIT
loop_tests() {
  local runs="${PBCI_LOOP_RUNS:-10}" limit="${PBCI_LOOP_SECONDS:-1200}" load="${PBCI_LOOP_LOAD:-1}" t0=$SECONDS
  local list ntests cpus threads i g out c n started=0 result=pass failed="" cut="" pkgs p names full x
  local -a pre expr
  if [ "$scoped" = 1 ]; then echo "PBCI loop skipped 0 reason=scoped"; return; fi
  if [ -z "$BASE" ]; then echo "PBCI loop skipped 0 reason=no-base"; return; fi
  if [ "$runs" = 0 ]; then echo "PBCI loop skipped 0 reason=off"; return; fi
  list="$(changed_tests "$SRC" "$BASE")"
  [ "$mesh_ran" = 1 ] || list="$(printf '%s\n' "$list" | grep -v '^itest podbay-cli mesh ')"
  list="$(printf '%s\n' "$list" | grep -v '^$')"
  if [ -z "$list" ]; then echo "PBCI loop skipped 0 reason=no-new-or-changed-tests"; return; fi
  ntests="$(printf '%s\n' "$list" | grep -c .)"
  pkgs="$(printf '%s\n' "$list" | awk '$1=="unit"{print $2}' | sort -u)"
  if [ -n "$pkgs" ]; then
    g=""
    for p in $pkgs; do
      names="$(printf '%s\n' "$list" | awk -v p="$p" '$1=="unit" && $2==p {print $3}' | paste -sd'|' -)"
      g+="${g:+ | }(package(=$p) & test(/(^|::)($names)\$/))"
    done
    pre+=("--workspace --lib --bins"); expr+=("$g")
  fi
  while read -r p n; do
    [ -n "$n" ] || continue
    if [ "$p $n" = "podbay-cli mesh" ]; then
      names="$(printf '%s\n' "$list" | awk '$1=="itest" && $2=="podbay-cli" && $3=="mesh" {print $4}' | paste -sd' ' -)"
      full="$(cargo test --locked -p podbay-cli --test mesh -- --list --format terse 2>/dev/null </dev/null | sed -n 's/: test$//p')"
      [ -n "$full" ] && names="$(for x in $names; do printf '%s\n' "$full" | awk -v x="$x" '$0==x || substr($0, length($0)-length(x)-1)=="::" x'; done | sort -u | paste -sd' ' -)"
      pre+=("ct"); expr+=("$names"); continue
    fi
    names="$(printf '%s\n' "$list" | awk -v p="$p" -v n="$n" '$1=="itest" && $2==p && $3==n {print $4}' | paste -sd'|' -)"
    pre+=("-p $p --test $n"); expr+=("test(/(^|::)($names)\$/)")
  done < <(printf '%s\n' "$list" | awk '$1=="itest"{print $2, $3}' | sort -u)
  cpus="$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 2)"; threads=$((cpus * 2))
  if [ "$load" = 1 ]; then
    for ((i = 0; i < cpus; i++)); do sh -c 'while :; do :; done' pbci-load & LOAD_PIDS+=" $!"; done
  fi
  echo "=== loop: $ntests new or changed tests, $runs runs, $threads test threads, load=$load"
  i=0
  while [ "$i" -lt "$runs" ]; do
    i=$((i + 1))
    for g in "${!pre[@]}"; do
      if [ "${pre[$g]}" = ct ]; then
        out=$(cargo test --locked -p podbay-cli --test mesh -- --exact ${expr[$g]} 2>&1 </dev/null); c=$?
        echo "$out"
        n="$(printf '%s\n' "$out" | sed -nE 's/^running ([0-9]+) tests?.*/\1/p' | head -1)"; started=$((started + ${n:-0}))
        if [ "$c" != 0 ]; then
          result=fail
          n="$(printf '%s\n' "$out" | ct_failed | sed 's/^/podbay-cli::mesh:/' | paste -sd+ -)"
          failed+="${failed:++}${n:-build}"
        fi
        continue
      fi
      out=$(cargo nextest run --locked --no-fail-fast --no-tests=pass --final-status-level fail --test-threads "$threads" ${pre[$g]} -E "${expr[$g]}" 2>&1 </dev/null); c=$?
      echo "$out"
      n="$(printf '%s\n' "$out" | sed -nE 's/^ *Starting ([0-9]+) tests?.*/\1/p' | head -1)"; started=$((started + ${n:-0}))
      if [ "$c" != 0 ]; then
        result=fail
        n="$(printf '%s\n' "$out" | nx_failed | awk '{print $2 ":" $3}' | paste -sd+ -)"
        failed+="${failed:++}${n:-build}"
      fi
    done
    [ "$result" = fail ] && break
    if [ "$i" = 1 ] && [ "$started" = 0 ]; then stop_load; echo "PBCI loop skipped $((SECONDS - t0)) reason=no-linux-tests"; return; fi
    if [ $((SECONDS - t0)) -ge "$limit" ] && [ "$i" -lt "$runs" ]; then cut=time-limit; break; fi
  done
  stop_load
  local rest="tests=$ntests,runs=$i/$runs,load=$load${failed:+,failed=$failed}${cut:+,cut=$cut}"
  echo "PBCI loop $result $((SECONDS - t0)) $rest"
  [ "$result" = fail ] && fails=$((fails + 1))
}
loop_tests

[ -n "$QPASS" ] && echo "PBCI quarantined pass-on-retry 0 n=$(printf '%s' "$QPASS" | tr '+' '\n' | grep -c .),tests=$QPASS"
exit $fails
