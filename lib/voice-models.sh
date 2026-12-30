#!/usr/bin/env bash
# The voice tool set's model files (lib/voice-models.txt): whisper.cpp's model for dictate and Kokoro's for
# spoken alerts, each from a pinned URL and checked against its pinned sha256.
#
# Usage: voice-models.sh ensure
#   Downloads each model that is missing. A file already at a model's path is left alone, whatever it holds.
#   A download goes to a temporary file beside it and is moved into place only once its sha256 matches; the
#   temporary file is removed when the download fails or the script is interrupted.
#   With CI set it downloads nothing: these are hundreds of megabytes.
# Exit 0, or 1 when a download failed.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
TABLE="$REPO/lib/voice-models.txt"
FAILED=0
PARTIAL=""
trap '[ -z "$PARTIAL" ] || rm -f "$PARTIAL"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

say() { echo "voice-models: $*" >&2; }
sha256() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi | awk '{ print $1 }'; }

ensure_model() { # <path under $HOME> <sha256> <url>
  local dest="$HOME/$1" sum="$2" url="$3" dir tmp got
  if [ -e "$dest" ] || [ -L "$dest" ]; then return 0; fi
  dir="$(dirname "$dest")"
  { mkdir -p "$dir" && tmp="$(mktemp "$dir/.${dest##*/}.XXXXXX")"; } || { FAILED=1; return; }
  PARTIAL="$tmp"
  say "downloading $url"
  if ! curl -fL --retry 3 --progress-bar -o "$tmp" "$url" </dev/null || [ ! -s "$tmp" ]; then
    say "could not fetch $url"; rm -f "$tmp"; FAILED=1; return
  fi
  got="$(sha256 "$tmp")"
  if [ "$got" != "$sum" ]; then
    say "${dest##*/} failed its sha256 check (expected $sum, got ${got:-none}); not installing it"; rm -f "$tmp"; FAILED=1; return
  fi
  if chmod 644 "$tmp" && mv -f "$tmp" "$dest"; then say "installed $dest"; else rm -f "$tmp"; FAILED=1; fi
  PARTIAL=""
}

[ "${1:-}" = ensure ] || { echo "usage: voice-models.sh ensure" >&2; exit 2; }
[ -f "$TABLE" ] || { say "no $TABLE"; exit 1; }
if [ -n "${CI:-}" ]; then say "CI is set; not downloading the voice models"; exit 0; fi
while read -r _ path sum url; do ensure_model "$path" "$sum" "$url"; done < <(awk '$1 == "model"' "$TABLE")
exit "$FAILED"
