#!/usr/bin/env bats
# bin/fence and the pre-push hook: the fence that keeps private words and values out of this public repository.
# Intent: the fence ask (a machine-only word list that is never printed, a pre-push hook, a public scan that
# needs no list). Every test runs with a throwaway HOME and throwaway repos; the word is a made-up one.

REPO="$BATS_TEST_DIRNAME/.."
FENCE="$REPO/bin/fence"
GITC=(git -c user.name=test -c user.email=test@example.invalid -c init.defaultBranch=main)

setup() {
  local tmp="${TMPDIR:-/tmp}"
  TEST_ROOT="$(mktemp -d "${tmp%/}/fence-test.XXXXXXXX")"
  export HOME="$TEST_ROOT/home"
  mkdir -p "$HOME/.config/dotfiles"
  unset XDG_CONFIG_HOME DOTFILES_FENCE_LIST DOTFILES_FENCE_REQUIRED
  LIST="$HOME/.config/dotfiles/fence.txt"
  printf '# a comment\nquokka\n' > "$LIST"
  chmod 600 "$LIST"
  W="$TEST_ROOT/work"
  "${GITC[@]}" init --quiet "$W"
}

teardown() { case "${TEST_ROOT:-}" in */fence-test.*) rm -rf "$TEST_ROOT" ;; esac; }

commit_all() { "${GITC[@]}" -C "$W" add -A && "${GITC[@]}" -C "$W" commit --quiet -m "$1"; }

@test "a listed word in a tracked file or path fails with the place and never the word" {
  printf 'one\nthe Quokka lives here\n' > "$W/notes.md"
  mkdir "$W/quokka-docs"; echo clean > "$W/quokka-docs/a.txt"
  commit_all c
  run "$FENCE" "$W"
  [ "$status" -eq 1 ]
  [[ "$output" == *"notes.md:2"* ]] || false
  [[ "$output" == *"***-docs/a.txt (path)"* ]] || false
  [[ "$output" != *[Qq]uokka* ]] || false
}

@test "a clean tree passes, and a word inside a longer word is not a hit" {
  printf 'quokkaland and xquokka\n' > "$W/a.txt"
  commit_all c
  run "$FENCE" "$W"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "an untracked file is not scanned" {
  echo base > "$W/a.txt"; commit_all c
  echo quokka > "$W/untracked.txt"
  run "$FENCE" "$W"
  [ "$status" -eq 0 ]
}

@test "a list that others can read is refused" {
  echo base > "$W/a.txt"; commit_all c
  chmod 644 "$LIST"
  run "$FENCE" "$W"
  [ "$status" -eq 1 ]
  [[ "$output" == *"readable by others"* ]] || false
}

@test "no list warns and passes; DOTFILES_FENCE_REQUIRED=1 fails" {
  rm "$LIST"
  echo quokka > "$W/a.txt"; commit_all c
  run "$FENCE" "$W"
  [ "$status" -eq 0 ]
  [[ "$output" == *"no word list"* ]] || false
  DOTFILES_FENCE_REQUIRED=1 run "$FENCE" "$W"
  [ "$status" -eq 1 ]
  [[ "$output" == *"no word list"* ]] || false
}

@test "a list with no words counts as no list, and one that cannot be read never does" {
  echo quokka > "$W/a.txt"; commit_all c
  printf '# only a comment\n\n# and one with a CR\r\n\r\n' > "$LIST"
  run "$FENCE" "$W"
  [ "$status" -eq 0 ]
  [[ "$output" == *"nothing was scanned"* ]] || false
  DOTFILES_FENCE_REQUIRED=1 run "$FENCE" "$W"
  [ "$status" -eq 1 ]
  printf 'quokka\n' > "$LIST"; chmod 200 "$LIST"
  run "$FENCE" "$W"
  [ "$status" -eq 1 ]
}

@test "DOTFILES_FENCE_LIST names another list" {
  echo quokka > "$W/a.txt"; commit_all c
  printf 'unrelated\n' > "$TEST_ROOT/other.txt"; chmod 600 "$TEST_ROOT/other.txt"
  DOTFILES_FENCE_LIST="$TEST_ROOT/other.txt" run "$FENCE" "$W"
  [ "$status" -eq 0 ]
}

# --- the pre-push hook ---------------------------------------------------------------------------------

hook_repo() { # a clone of an empty bare remote with core's hooks enabled and core's bin/fence in place
  git init --quiet --bare "$TEST_ROOT/remote.git"
  git clone --quiet "$TEST_ROOT/remote.git" "$TEST_ROOT/clone" 2>/dev/null
  C="$TEST_ROOT/clone"
  mkdir -p "$C/bin" "$C/lib"
  cp "$REPO/bin/fence" "$C/bin/"; cp "$REPO/lib/fence.pl" "$C/lib/"
  cp -R "$REPO/.githooks" "$C/.githooks"
  rm "$C/.githooks/pre-commit" # needs gitleaks; this test is about the push
  git -C "$C" config core.hooksPath .githooks
  git -C "$C" checkout --quiet -b main
  echo base > "$C/a.txt"; git -C "$C" add -A; "${GITC[@]}" -C "$C" commit --quiet -m base
}
cpush() { git -C "$C" push "$@" 2>&1; }

@test "the pre-push hook refuses a push whose commit adds a listed word, even one a later commit removes" {
  hook_repo
  echo quokka > "$C/b.txt"; git -C "$C" add -A; "${GITC[@]}" -C "$C" commit --quiet -m leak
  git -C "$C" rm --quiet b.txt; "${GITC[@]}" -C "$C" commit --quiet -m undo
  run cpush origin main
  echo "$output"
  [ "$status" -ne 0 ]
  [[ "$output" == *"b.txt:1"* ]] || false
  [[ "$output" != *[Qq]uokka* ]] || false
  [ -z "$(git -C "$TEST_ROOT/remote.git" branch --list main)" ]
}

@test "the pre-push hook lets a clean push and a branch deletion through, and ignores commits already pushed" {
  hook_repo
  run cpush origin main
  [ "$status" -eq 0 ]
  echo quokka > "$C/old.txt"; git -C "$C" add -A; "${GITC[@]}" -C "$C" commit --quiet -m old
  git -C "$C" push --quiet --no-verify origin main 2>&1
  echo fine > "$C/new.txt"; git -C "$C" add -A; "${GITC[@]}" -C "$C" commit --quiet -m new
  run cpush origin main
  echo "$output"
  [ "$status" -eq 0 ]
  git -C "$C" branch other
  run cpush origin other
  [ "$status" -eq 0 ]
  run cpush origin --delete other
  [ "$status" -eq 0 ]
}

# Intent: pushes went out from a clone whose hooks were never enabled, and nothing said the word-list scan had not run.
@test "the push command AGENTS.md gives runs the hook in a clone that never enabled it" {
  hook_repo
  git -C "$C" config --unset core.hooksPath
  mkdir "$C/docs"; echo quokka > "$C/docs/leak.txt"; git -C "$C" add -A; "${GITC[@]}" -C "$C" commit --quiet -m leak
  local push; push="$(grep -oE 'git -c [^ `]+ push' "$REPO/AGENTS.md")"
  from_docs() { (cd "$C/docs" && $push origin main); } # a push may start in any folder of the clone
  run from_docs
  echo "$output"
  [ "$status" -ne 0 ]
  [[ "$output" == *":docs/leak.txt:1"* ]] || false
  [ -z "$(git -C "$TEST_ROOT/remote.git" branch --list main)" ]
}

@test "a push the hook lets through says whether the word-list scan ran, and holds nothing from the list" {
  hook_repo
  scan_line() { grep 'word-list scan' <<<"$output"; }
  run cpush origin main
  [ "$status" -eq 0 ]
  [ "$(scan_line)" = "fence: word-list scan ran on the new commits up to $(git -C "$C" rev-parse --short main): no listed word" ]

  echo quokka > "$C/leak.txt"; git -C "$C" add -A; "${GITC[@]}" -C "$C" commit --quiet -m leak
  run cpush origin main
  [ "$status" -ne 0 ]
  [ -z "$(scan_line)" ] # refused: no line that could be quoted as a pass

  printf '# no words yet\n' > "$LIST"
  run cpush origin main
  [ "$status" -eq 0 ]
  [ "$(scan_line)" = "fence: word-list scan did not run: this machine has no words to look for" ]

  rm "$LIST"
  echo more > "$C/more.txt"; git -C "$C" add -A; "${GITC[@]}" -C "$C" commit --quiet -m more
  run cpush origin main
  [ "$status" -eq 0 ]
  [ "$(scan_line)" = "fence: word-list scan did not run: this machine has no words to look for" ]
}

# --- the public scan -----------------------------------------------------------------------------------
# Values are built from parts so this file holds none of them.

@test "the public scan flags private IPv4 ranges, real-looking emails and op:// paths with file and line" {
  local o2=20 d=4 host=corp-mail
  local p=10 q=192.168 r=172 s=100.64 vault=Personal
  {
    echo fine
    echo "server $p.$o2.30.$d"
    echo "lan $q.1.$d and $r.16.0.$d and $r.31.255.$d and cgnat $s.$o2.$d"
    echo "mail jane.doe@$host.io"
    echo "ref op:/""/$vault/bank/password"
  } > "$W/a.md"
  commit_all c
  run "$FENCE" --public "$W"
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"a.md:2: private IPv4 address"* ]] || false
  [[ "$output" == *"a.md:3: private IPv4 address"* ]] || false
  [[ "$output" == *"a.md:4: email address"* ]] || false
  [[ "$output" == *"a.md:5: op:/"*"/ path"* ]] || false
  # a public CI log must not repeat what it found
  [[ "$output" != *"$p.$o2"* && "$output" != *"$q"* && "$output" != *"$host"* && "$output" != *"$vault"* ]] || false
  [ "$(grep -c 'private IPv4 address' <<<"$output")" -eq 5 ]
}

@test "the public scan accepts public IPs, placeholders and no-reply addresses" {
  local d=4
  {
    echo "dns 8.8.8.$d and 172.32.0.$d and 172.15.0.$d and 11.20.30.$d and version 1.10.20.30.$d"
    echo "you@example.com a@b.invalid 12345+octo@users.noreply.github.com noreply@anthropic.com git@github.com:o/r.git"
    echo "op://<vault>/<item>/<field> op://vault/item/field op://example-vault/x/y op://v/i/f op://..."
  } > "$W/a.md"
  commit_all c
  run "$FENCE" --public "$W"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "the public scan lets lib/fence-allow.txt allow an exact value" {
  mkdir -p "$W/bin" "$W/lib"
  cp "$FENCE" "$W/bin/"; cp "$REPO/lib/fence.pl" "$W/lib/"
  local d=3
  printf '# examples\n10.1.2.%s\n' "$d" > "$W/lib/fence-allow.txt"
  printf 'b 10.1.2.%s\na 10.1.2.%s\n' "$((d + 1))" "$d" > "$W/a.md"
  commit_all c
  run "$W/bin/fence" --public "$W"
  [ "$status" -eq 1 ]
  [[ "$output" == *"a.md:1:"* ]] || false # the value that is not listed
  [[ "$output" != *"a.md:2:"* ]] || false
}

@test "this repository passes its own public scan" {
  run "$FENCE" --public "$REPO"
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "every value in lib/fence-allow.txt is shown in the documentation, not only in code or tests" {
  # Intent: the allowlist holds documented example values; synthetic test values are built from parts instead.
  local v n=0
  while IFS= read -r v; do
    [ -n "$v" ] && [ "${v#\#}" = "$v" ] || continue
    n=$((n + 1))
    [ -n "$(git -C "$REPO" grep -lF -e "$v" -- '*.md' ':!lib')" ] || { echo "not in any .md file: entry $n"; false; }
  done < "$REPO/lib/fence-allow.txt"
  [ "$n" -gt 0 ]
}

@test "a symlink is judged by the target text it stores and is never followed" {
  echo "has quokka inside" > "$TEST_ROOT/outside.txt"
  ln -s "$TEST_ROOT/outside.txt" "$W/safe-link"
  ln -s "somewhere/quokka/file" "$W/bad-link"
  commit_all c
  run "$FENCE" "$W"
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == "bad-link:1" ]] || false # the stored target of one link; the other's file is not read
  [[ "$output" != *[Qq]uokka* ]] || false
}

@test "a content hit in a file whose path holds a word hides the word in the path too" {
  mkdir "$W/dir"; echo "x quokka" > "$W/dir/quokka-file.txt"; echo "x quokka" > "$W/dir/other.txt"
  commit_all c
  run "$FENCE" "$W"
  [ "$status" -eq 1 ]
  [[ "$output" == *"dir/***-file.txt (path)"* ]] || false
  [[ "$output" == *"dir/other.txt:1"* ]] || false
  [[ "$output" != *[Qq]uokka* ]] || false
  run "$FENCE" --range "main" "$W"
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"dir/***-file.txt:1"* ]] || false
  [[ "$output" != *[Qq]uokka* ]] || false
}

@test "a push is judged against the destination's own branches, not stale remote-tracking refs" {
  hook_repo
  # origin/main, as this clone knows it, holds the leaky commit; the push goes to another bare repo by origin's pushurl
  echo quokka > "$C/leak.txt"; git -C "$C" add -A; "${GITC[@]}" -C "$C" commit --quiet -m leak
  git -C "$C" push --quiet --no-verify origin main 2>&1
  git init --quiet --bare "$TEST_ROOT/other.git"
  git -C "$C" config remote.origin.pushurl "$TEST_ROOT/other.git"
  run cpush origin main
  echo "$output"
  [ "$status" -ne 0 ]
  [[ "$output" == *"leak.txt:1"* ]] || false
}

@test "the pre-push hook sees lines a merge adds and paths with no added line" {
  hook_repo
  git -C "$C" push --quiet origin main 2>&1
  git -C "$C" checkout --quiet -b side; printf 'one\ntwo\n' > "$C/b.txt"; git -C "$C" add -A; "${GITC[@]}" -C "$C" commit --quiet -m side
  git -C "$C" checkout --quiet main; echo main > "$C/c.txt"; git -C "$C" add -A; "${GITC[@]}" -C "$C" commit --quiet -m main
  git -C "$C" push --quiet origin main side 2>&1
  "${GITC[@]}" -C "$C" merge --quiet --no-commit side >/dev/null
  printf 'one\ntwo\nquokka\n' > "$C/b.txt"; : > "$C/empty-quokka"; git -C "$C" add -A
  "${GITC[@]}" -C "$C" commit --quiet -m merge
  run cpush origin main
  echo "$output"
  [ "$status" -ne 0 ]
  [[ "$output" == *"b.txt:3"* ]] || false
  [[ "$output" == *"***"*"(path)"* ]] || false
  [[ "$output" != *[Qq]uokka* ]] || false
}

@test "a merge adds no hit for lines a parent already published" {
  hook_repo
  git -C "$C" push --quiet origin main 2>&1
  git -C "$C" checkout --quiet -b side; echo quokka > "$C/b.txt"; git -C "$C" add -A; "${GITC[@]}" -C "$C" commit --quiet -m side
  git -C "$C" push --quiet --no-verify origin side 2>&1
  git -C "$C" checkout --quiet main; echo main > "$C/c.txt"; git -C "$C" add -A; "${GITC[@]}" -C "$C" commit --quiet -m main
  "${GITC[@]}" -C "$C" merge --quiet --no-commit side >/dev/null
  echo merged >> "$C/b.txt"; git -C "$C" add -A; "${GITC[@]}" -C "$C" commit --quiet -m merge
  run cpush origin main
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "with no list the pre-push hook warns, passes and never contacts the destination" {
  rm "$LIST"
  hook_repo
  echo quokka > "$C/leak.txt"; git -C "$C" add -A; "${GITC[@]}" -C "$C" commit --quiet -m leak
  GIT_TRACE="$TEST_ROOT/trace.log" run cpush origin main
  echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"no word list"* ]] || false
  grep -q 'run_command: .githooks/pre-push' "$TEST_ROOT/trace.log" # the hook did run
  ! grep -q 'git ls-remote' "$TEST_ROOT/trace.log"
}

@test "the pre-push hook asks the destination once for a push of several branches" {
  hook_repo
  git -C "$C" branch other
  GIT_TRACE="$TEST_ROOT/trace.log" run cpush origin main other
  echo "$output"
  [ "$status" -eq 0 ]
  [ "$(grep -c 'built-in: git ls-remote' "$TEST_ROOT/trace.log")" -eq 1 ]
}

@test "the pre-push hook does not flag a deleted path or a path a merge inherits from a published parent" {
  hook_repo
  git -C "$C" push --quiet origin main 2>&1
  git -C "$C" checkout --quiet -b side; : > "$C/quokka-old.txt"; echo x > "$C/s.txt"; git -C "$C" add -A; "${GITC[@]}" -C "$C" commit --quiet -m side
  git -C "$C" push --quiet --no-verify origin side 2>&1
  git -C "$C" checkout --quiet main; echo m > "$C/m.txt"; git -C "$C" add -A; "${GITC[@]}" -C "$C" commit --quiet -m main
  "${GITC[@]}" -C "$C" merge --quiet --no-commit side >/dev/null
  echo more >> "$C/s.txt"; git -C "$C" add -A; "${GITC[@]}" -C "$C" commit --quiet -m merge
  git -C "$C" rm --quiet quokka-old.txt; "${GITC[@]}" -C "$C" commit --quiet -m delete
  run cpush origin main
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "the pre-push hook reads the same records whatever diff settings the user has" {
  hook_repo
  git -C "$C" config diff.noprefix true
  git -C "$C" config color.ui always
  git -C "$C" config diff.renames copies
  mkdir "$C/d"; echo "a quokka" > "$C/d/b.txt"; git -C "$C" add -A; "${GITC[@]}" -C "$C" commit --quiet -m leak
  run cpush origin main
  echo "$output"
  [ "$status" -ne 0 ]
  [[ "$output" == *"d/b.txt:1"* ]] || false
}

@test "a public scan hides a private value in a file name too, and flags the name" {
  local ip="10.20.30.""4"
  echo fine > "$W/host-$ip.md"
  commit_all c
  run "$FENCE" --public "$W"
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == "host-***.md (path): private IPv4 address" ]] || false
  echo "a line $ip" > "$W/plain.md"; commit_all d
  run "$FENCE" --public "$W"
  [[ "$output" != *"$ip"* ]] || false
}

@test "a tracked file under a folder that is now a link is not read through the link" {
  mkdir "$W/d"; echo "a quokka" > "$W/d/f.txt"; commit_all c
  mkdir "$TEST_ROOT/elsewhere"; echo clean > "$TEST_ROOT/elsewhere/f.txt"
  rm -r "$W/d"; ln -s "$TEST_ROOT/elsewhere" "$W/d"
  run "$FENCE" "$W"
  echo "$output"
  [ "$status" -eq 1 ]
  [[ "$output" == *"d/f.txt: a folder on its path is a link"* ]] || false
}

@test "the pre-push hook scans a file whose patch label git quotes" {
  hook_repo
  printf 'a quokka\n' > "$C/we \"ird\"	name.txt"
  git -C "$C" add -A; "${GITC[@]}" -C "$C" commit --quiet -m leak
  run cpush origin main
  echo "$output"
  [ "$status" -ne 0 ]
  [[ "$output" == *":we \"ird\""*"name.txt:1"* ]] || false # commit:path:line, from the commits' patch, not a whole-tree scan
  [[ "$output" != *[Qq]uokka* ]] || false
}

@test "a push that only deletes branches passes with a missing or unreadable list" {
  hook_repo
  git -C "$C" push --quiet origin main 2>&1
  git -C "$C" branch other; git -C "$C" push --quiet origin other 2>&1
  rm "$LIST"
  DOTFILES_FENCE_REQUIRED=1 run cpush origin --delete other
  echo "$output"
  [ "$status" -eq 0 ]
  printf 'quokka\n' > "$LIST"; chmod 644 "$LIST"
  git -C "$C" branch other2; git -C "$C" push --quiet --no-verify origin other2 2>&1
  run cpush origin --delete other2
  [ "$status" -eq 0 ]
  echo more > "$C/n.txt"; git -C "$C" add -A; "${GITC[@]}" -C "$C" commit --quiet -m more
  run cpush origin main
  [ "$status" -ne 0 ] # a push with commits still needs a usable list
  [[ "$output" == *"readable by others"* ]] || false
}

@test "fence --range refuses an empty revision spec instead of scanning the whole tree" {
  echo quokka > "$W/a.txt"; commit_all c
  run "$FENCE" --range "" "$W"
  [ "$status" -eq 2 ]
  [ -z "$(grep -v '^fence: ' <<<"$output")" ]
}

@test "the pre-push hook reads a file git calls binary whole, as the standalone scan does" {
  hook_repo
  printf '*.dat -diff\n' > "$C/.gitattributes"
  printf 'a quokka\n' > "$C/notes.dat"
  printf 'quokka\0\n' > "$C/blob.bin"
  git -C "$C" add -A; "${GITC[@]}" -C "$C" commit --quiet -m leak
  run "$FENCE" "$C"
  [ "$status" -ne 0 ]
  [[ "$output" == *"notes.dat:1"* && "$output" == *"blob.bin:1"* ]] || false
  run cpush origin main
  echo "$output"
  [ "$status" -ne 0 ]
  [[ "$output" == *":notes.dat:1"* ]] || false
  [[ "$output" == *":blob.bin:1"* ]] || false
  [[ "$output" != *[Qq]uokka* ]] || false
}

@test "a push does not read a binary file it left alone, and a clean new one passes" {
  hook_repo
  printf '*.dat -diff\n' > "$C/.gitattributes"
  printf 'a quokka\n' > "$C/old.dat"
  git -C "$C" add -A; "${GITC[@]}" -C "$C" commit --quiet -m old
  git -C "$C" push --quiet --no-verify origin main 2>&1
  printf 'fine\0\n' > "$C/new.dat"; git -C "$C" add -A; "${GITC[@]}" -C "$C" commit --quiet -m new
  run cpush origin main
  echo "$output"
  [ "$status" -eq 0 ]
}

@test "the pre-push hook still scans every ref when a command it runs reads standard input" {
  hook_repo
  git -C "$C" push --quiet origin main 2>&1
  git -C "$C" checkout --quiet -b second
  echo quokka > "$C/leak.txt"; git -C "$C" add -A; "${GITC[@]}" -C "$C" commit --quiet -m leak
  git -C "$C" checkout --quiet -b third main
  echo fine > "$C/ok.txt"; git -C "$C" add -A; "${GITC[@]}" -C "$C" commit --quiet -m ok
  mv "$C/bin/fence" "$C/bin/fence.real"
  printf '#!/bin/bash\ncat >/dev/null\nexec "$(dirname "$0")/fence.real" "$@"\n' > "$C/bin/fence"; chmod +x "$C/bin/fence"
  run cpush origin third second
  echo "$output"
  [ "$status" -ne 0 ]
  [[ "$output" == *":leak.txt:1"* ]] || false
}

@test "a push that deletes one branch and pushes another is judged on the pushed one" {
  hook_repo
  git -C "$C" push --quiet origin main 2>&1
  git -C "$C" branch gone; git -C "$C" push --quiet origin gone 2>&1
  echo quokka > "$C/leak.txt"; git -C "$C" add -A; "${GITC[@]}" -C "$C" commit --quiet -m leak
  run cpush origin :gone main
  echo "$output"
  [ "$status" -ne 0 ]
  [[ "$output" == *":leak.txt:1"* ]] || false
}
