#!/usr/bin/env bash
# Shared by tests/openclaw-backup-proof.bats (the real run) and tests/openclaw-backup.bats (its rejection cases).
# One typed `sessions --json` document (a count, a total, no more pages, a list of sessions), whose keys, with an
# optional agent prefix removed, are exactly proof-session-1..n once each. Double quotes only: it is also embedded in the
# probing launcher. Reads the release's own output shape from its code; unobserved until the proof has run.
SESSION_LIST_CHECK='import json, re, sys
n = int(sys.argv[1])
d = json.load(sys.stdin)
ok = isinstance(d, dict) and isinstance(d.get("sessions"), list) and d.get("count") == n and d.get("totalCount") == n and d.get("hasMore") is False
keys = [re.sub("^agent:proofa:", "", s.get("key", "")) if isinstance(s, dict) and isinstance(s.get("key"), str) else None for s in d["sessions"]] if ok else []
sys.exit(0 if ok and sorted(keys, key=str) == sorted("proof-session-%d" % i for i in range(1, n + 1)) else 1)'

# <n> <command...> : the command exits 0 and its output is one typed list of exactly n known sessions. Both must hold:
# a well-formed list from a failed call does not count.
sessions_listed() {
  local n="$1" out
  shift
  out="$("$@" 2>/dev/null)" || return 1
  python3 -I -c "$SESSION_LIST_CHECK" "$n" <<<"$out"
}
