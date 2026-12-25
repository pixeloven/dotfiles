#!/usr/bin/env bats
# dotfiles toolsets: status, list, on and off for the optional tool sets and their single tools. A stub brew and chezmoi log
# their calls; nothing is installed and chezmoi apply never runs.

REPO="$BATS_TEST_DIRNAME/.."
SCRIPT="$REPO/home/dot_local/libexec/dotfiles/executable_toolsets"
CHEZMOI="$(command -v chezmoi || true)" # the real one, before setup puts a stub first on PATH

setup() {
  export HOME="$(mktemp -d)" TOOLSETS_REPO="$REPO" TOOLSETS_OS=darwin
  unset XDG_CONFIG_HOME
  CONFIG="$HOME/.config/chezmoi/chezmoi.toml"
  mkdir -p "$HOME/.config/chezmoi" "$HOME/bin"
  printf 'sourceDir = "~/Development/dotfiles"\n\n[data]\nterminal = "ghostty"\n# kept\nagentPlugins = false\n' > "$CONFIG"
  # brew: installed formulae, casks and taps come from files, so uninstall and untap change what it reports.
  printf 'helm\nsiderolabs/tap/talosctl\nansible\n' > "$HOME/formulae"
  : > "$HOME/casks"
  printf 'siderolabs/tap\n' > "$HOME/taps"
  cat > "$HOME/bin/brew" <<'STUB'
#!/bin/sh
echo "brew $*" >> "$HOME/calls"
case "$1" in
  list) if [ "$2" = --cask ]; then cat "$HOME/casks"; else cat "$HOME/formulae"; fi ;;
  tap) cat "$HOME/taps" ;;
  untap) grep -vxF "$2" "$HOME/taps" > "$HOME/t"; mv "$HOME/t" "$HOME/taps" ;;
  uninstall) shift; kind=formulae; [ "$1" = --cask ] && { kind=casks; shift; }
    for f in "$@"; do grep -vxF "$f" "$HOME/$kind" > "$HOME/f"; mv "$HOME/f" "$HOME/$kind"; done ;;
esac
STUB
  printf '#!/bin/sh\necho "chezmoi $*" >> "$HOME/calls"\n' > "$HOME/bin/chezmoi"
  chmod +x "$HOME/bin/"*
  export PATH="$HOME/bin:$PATH"
}

teardown() { rm -rf "$HOME"; }

@test "list shows every set with what it is for, one tool or a group, and its tools on this OS" {
  run "$SCRIPT" list
  [ "$status" -eq 0 ]
  [ "$(grep -v '^ ' <<<"$output" | awk '{ print $1 }' | paste -sd ' ' -)" = "cluster-ops infra-as-code cloud containers voice browser-automation agent-tooling agents creative desktop-chat editor notes container-engine streaming" ]
  [[ "$output" == *"cluster-ops        Operate Kubernetes and Talos clusters (group of 5)"$'\n'"  kubectl          Kubernetes command-line client [kubernetes-cli]"* ]] || false
  [[ "$output" == *"  talosctl         Talos Linux node and cluster CLI [siderolabs/tap/talosctl]"* ]] || false
  [[ "$output" == *"cloud              Manage AWS cloud accounts from the terminal (one tool)"* ]] || false
  [[ "$output" == *"voice              Spoken alerts and push-to-talk dictation (group of 2)"* ]] || false
  [[ "$output" == *"  voiceink         Push-to-talk dictation app (macOS) [cask:voiceink]"* ]] || false
  [[ "$output" != *pulseaudio* ]] || false
  TOOLSETS_OS=linux run "$SCRIPT" list
  [[ "$output" == *"voice              Spoken alerts and push-to-talk dictation (group of 3)"* ]] || false
  [[ "$output" == *"  whisper.cpp      Local speech-to-text for dictate (Linux) [whisper.cpp]"* ]] || false
  [[ "$output" != *voiceink* ]] || false
}

@test "lib/toolsets.txt: every set, tool and app has a description, names are unique, and aliases name real tools" {
  local rows
  rows="$(awk -F '|' -v OFS='|' '/^[[:space:]]*#/ || !NF { next } { for (i = 1; i <= NF; i++) gsub(/^[[:space:]]+|[[:space:]]+$/, "", $i); print }' "$REPO/lib/toolsets.txt")"
  ! awk -F '|' '$1 != "set" && $1 != "tool" && $1 != "app" && $1 != "alias"' <<<"$rows" | grep . || false
  ! awk -F '|' '($1 == "set" && (NF != 3 || $3 == "")) || (($1 == "tool" || $1 == "app") && (NF != 5 || $5 == "")) || ($1 == "app" && $4 != "on" && $4 != "-") || ($1 == "alias" && NF != 4)' <<<"$rows" | grep . || false
  # Set, tool and app names share one namespace, since dotfiles toolsets on|off takes any of them. An old set
  # name may only repeat the name of the one tool it stands for (terraform, ansible, aws).
  [ -z "$(awk -F '|' '$1 == "tool" || $1 == "app" { print $3 } $1 == "set" { print $2 }' <<<"$rows" | sort | uniq -d)" ]
  [ -z "$(awk -F '|' '$1 == "app" { print $3 } $1 == "set" || $1 == "alias" { print $2 }' <<<"$rows" | sort | uniq -d)" ]
  ! awk -F '|' '$1 == "tool" { t[$3] = 1 } $1 == "alias" && ($2 in t) && $4 != $2 { print $2 }' <<<"$rows" | grep . || false
  # A set holds tools or apps, never both; the defaults are today's: herdr-cli, claude-code and codex.
  [ -z "$(awk -F '|' '$1 == "tool" { t[$2] = 1 } $1 == "app" { a[$2] = 1 } END { for (s in t) if (s in a) print s }' <<<"$rows")" ]
  [ "$(awk -F '|' '$1 == "app" && $4 == "on" { print $3 }' <<<"$rows" | paste -sd ' ' -)" = "herdr-cli claude-code codex" ]
  [ "$(awk -F '|' '$1 == "set" { print $2 }' <<<"$rows" | tail -n 1)" = streaming ]
  # Each tool's set exists; each alias names a set and that set's own tools.
  awk -F '|' '$1 == "set" { s[$2] = 1 } $1 == "tool" { t[$2 "/" $3] = 1; if (!($2 in s)) bad = bad " " $3 }
    $1 == "alias" { if (!($3 in s)) bad = bad " " $2; n = split($4, a, " "); for (i = 1; i <= n; i++) if (!(($3 "/" a[i]) in t)) bad = bad " " $2 "/" a[i] }
    END { if (bad != "") { print "bad:" bad; exit 1 } }' <<<"$rows"
  # The old set names, each still mapped.
  [ "$(awk -F '|' '$1 == "alias" { print $2 }' <<<"$rows" | paste -sd ' ' -)" = "kubernetes talos terraform ansible aws browser agent-dev" ]
}

@test "the command and the install scripts' template agree on which tools a config turns on" {
  [ -n "$CHEZMOI" ] || skip "no chezmoi"
  local data cmd tmpl
  for data in '{"toolsets":["kubernetes","agent-dev"],"toolsetsExclude":["treehouse"]}' \
    '{"toolsets":["cluster-ops","talos","cloud","future"],"toolsetsExclude":["helm","gone"]}' \
    '{"toolsets":["browser","terraform","containers"]}' '{"opsTools":true,"toolsetsExclude":["docker"]}' '{"toolsets":[]}'; do
    { echo '[data]'; jq -r 'to_entries[] | "\(.key) = \(.value | tojson)"' <<<"$data" | sed 's/","/", "/g'; } > "$CONFIG"
    cmd="$("$SCRIPT" status | awk '/^  / && $2 == "on" { print $1 }' | paste -sd ' ' -)"
    tmpl="$("$CHEZMOI" --source "$REPO" --config "$HOME/none.toml" execute-template --override-data "$data" '{{ includeTemplate "toolsets-tools" . }}' |
      tr ' ' '\n' | sed -n 's#^.*/##p' | grep -vxF -e pulseaudio -e whisper.cpp | paste -sd ' ' -)" # status shows darwin's tools
    [ "$cmd" = "$tmpl" ] || { echo "$data: command [$cmd] template [$tmpl]"; false; }
    case "$data" in *kubernetes*) [ "$cmd" = "kubectl helm argocd no-mistakes gh-axi tasks-axi quota-axi lavish-axi" ] ;; esac
  done
}

@test "status is the default: each set and tool on or off, and what is installed" {
  printf 'toolsets = ["talos"]\n' >> "$CONFIG"
  run "$SCRIPT"
  [ "$status" -eq 0 ]
  [[ "$output" == *"cluster-ops        on   Operate Kubernetes and Talos clusters"* ]] || false
  [[ "$output" == *"  talosctl         on   siderolabs/tap/talosctl: installed"$'\n'"  omnictl          on   siderolabs/tap/omnictl: not installed (dotfiles apply installs it)"* ]] || false
  [[ "$output" == *"  helm             off  helm: installed (it is off; \`dotfiles toolsets on helm\`"* ]] || false
  [[ "$output" == *"  kubectl          off  kubernetes-cli: not installed"$'\n'* ]] || false
  [[ "$output" == *"infra-as-code      off  Provision and configure infrastructure from code"* ]] || false
  [[ "$output" == *"  agent-browser    off  no Homebrew packages; dotfiles apply installs it (docs/browser.md)"* ]] || false
}

@test "status follows toolsetsExclude" {
  printf 'toolsets = ["cluster-ops"]\ntoolsetsExclude = ["helm"]\n' >> "$CONFIG"
  run "$SCRIPT" status
  [[ "$output" == *"  kubectl          on "* ]] || false
  [[ "$output" == *"  helm             off  helm: installed (it is off;"* ]] || false
}

@test "before re-init, opsTools = true means every set, and false or no key means none" {
  printf 'opsTools = true\n' >> "$CONFIG"
  run "$SCRIPT" status
  [ "$(grep -v ' (apps)$' <<<"$output" | grep -c '^[a-z-]* *on ')" -eq 7 ]
  sed -i.x 's/opsTools = true/opsTools = false/' "$CONFIG"
  run "$SCRIPT" status
  [ "$(grep -v ' (apps)$' <<<"$output" | grep -c '^[a-z-]* *off ')" -eq 7 ]
}

@test "no toolsets key means every set is off, voice and cloud included" {
  printf 'awscli\n' >> "$HOME/formulae"
  run "$SCRIPT" status
  [ "$status" -eq 0 ]
  [ "$(grep -v ' (apps)$' <<<"$output" | grep -c '^[a-z-]* *off ')" -eq 7 ]
  [[ "$output" == *"  aws              off  awscli: installed (it is off;"* ]] || false
}

@test "list keeps a versioned formula's @ and drops only another OS's @darwin or @linux entries" {
  local dir="$HOME/repo"
  mkdir -p "$dir/lib"
  printf 'set | db | Databases\ntool | db | pg | postgresql@16 python@3.12 openssl@3@darwin otheros-only@linux | Postgres\ntool | db | other | only@linux | Hidden here\n' > "$dir/lib/toolsets.txt"
  TOOLSETS_REPO="$dir" run "$SCRIPT" list
  [ "$status" -eq 0 ]
  [ "$output" = "db                 Databases (one tool)
  pg               Postgres [postgresql@16 python@3.12 openssl@3]" ]
}

@test "--help prints the whole header comment" {
  run "$SCRIPT" --help
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" == "dotfiles toolsets: show, turn on or turn off"* ]] || false
  [[ "$output" == *"TOOLSETS_OS one for the OS (darwin or linux; default: uname)." ]] || false
  [[ "$output" != *"set -uo"* ]] || false
}

@test "on adds whole sets, changes only the toolsets line, then applies the scripts" {
  cp "$CONFIG" "$HOME/before"
  run "$SCRIPT" on infra-as-code cluster-ops
  [ "$status" -eq 0 ]
  [[ "$output" == *"dotfiles toolsets: on: cluster-ops infra-as-code"* ]] || false
  [ "$(diff "$HOME/before" "$CONFIG" | grep '^[<>]')" = '> toolsets = ["cluster-ops", "infra-as-code"]' ]
  grep -qxF "chezmoi apply --include scripts" "$HOME/calls"
  run "$SCRIPT" on cloud
  grep -qxF 'toolsets = ["cluster-ops", "infra-as-code", "cloud"]' "$CONFIG"
  [ -e "$CONFIG.bak-dotfiles" ]
}

@test "on a single tool turns its set on with just that tool, and on its set brings the rest back" {
  run "$SCRIPT" on helm
  [ "$status" -eq 0 ]
  [[ "$output" == *"dotfiles toolsets: on: cluster-ops (without kubectl, argocd, talosctl, omnictl)"* ]] || false
  grep -qxF 'toolsets = ["cluster-ops"]' "$CONFIG"
  grep -qxF 'toolsetsExclude = ["kubectl", "argocd", "talosctl", "omnictl"]' "$CONFIG"
  run "$SCRIPT" on argocd
  grep -qxF 'toolsetsExclude = ["kubectl", "talosctl", "omnictl"]' "$CONFIG"
  run "$SCRIPT" on cluster-ops
  grep -qxF 'toolsetsExclude = []' "$CONFIG"
  [ "$output" = "dotfiles toolsets: on: cluster-ops" ]
}

@test "off a single tool keeps its set on and lists the tool in toolsetsExclude; the last one turns the set off" {
  printf 'toolsets = ["infra-as-code"]\n' >> "$CONFIG"
  run "$SCRIPT" off terraform
  [ "$status" -eq 0 ]
  grep -qxF 'toolsets = ["infra-as-code"]' "$CONFIG"
  grep -qxF 'toolsetsExclude = ["terraform"]' "$CONFIG"
  [[ "$output" == *"dotfiles toolsets: on: infra-as-code (without terraform)"* ]] || false
  [[ "$output" == *"stay installed"* ]] || false
  ! grep -q -e uninstall -e chezmoi "$HOME/calls" || false
  run "$SCRIPT" off ansible
  grep -qxF 'toolsets = []' "$CONFIG"
  grep -qxF 'toolsetsExclude = []' "$CONFIG"
}

@test "a tool with nothing for this OS never keeps its set on: off every voice tool on Linux turns voice off" {
  export TOOLSETS_OS=linux
  printf 'toolsets = ["voice"]\n' >> "$CONFIG"
  run "$SCRIPT" off ffmpeg pulseaudio whisper.cpp
  [ "$status" -eq 0 ]
  grep -qxF 'toolsets = []' "$CONFIG"
  [[ "$output" == *"dotfiles toolsets: on: none"* ]] || false
  printf 'toolsetsExclude = ["ffmpeg", "pulseaudio", "whisper.cpp"]\n' >> "$CONFIG"
  sed -i.x 's/^toolsets = \[\]$/toolsets = ["voice"]/' "$CONFIG"
  run "$SCRIPT" status
  [[ "$output" == *$'\nvoice              off  '* ]] || false
}

@test "an old set name in the config installs what it always did, and a change rewrites it with the new set names" {
  printf 'toolsets = ["kubernetes", "aws"]\n' >> "$CONFIG"
  run "$SCRIPT" status
  [[ "$output" == *"  kubectl          on "* ]] || false
  [[ "$output" == *"  talosctl         off "* ]] || false
  [[ "$output" == *"  aws              on "* ]] || false
  run "$SCRIPT" off argocd
  [ "$status" -eq 0 ]
  grep -qxF 'toolsets = ["cluster-ops", "cloud"]' "$CONFIG"
  grep -qxF 'toolsetsExclude = ["argocd", "talosctl", "omnictl"]' "$CONFIG"
  # Old names work as command arguments too.
  run "$SCRIPT" on talos
  grep -qxF 'toolsetsExclude = ["argocd"]' "$CONFIG"
  run "$SCRIPT" off kubernetes
  grep -qxF 'toolsetsExclude = ["kubectl", "helm", "argocd"]' "$CONFIG"
}

@test "off removes the sets and leaves their tools installed" {
  printf 'toolsets = ["cluster-ops", "cloud"]\n' >> "$CONFIG"
  run "$SCRIPT" off cloud
  [ "$status" -eq 0 ]
  grep -qxF 'toolsets = ["cluster-ops"]' "$CONFIG"
  [[ "$output" == *"stay installed"* ]] || false
  ! grep -q -e uninstall -e untap -e chezmoi "$HOME/calls" || false
  ! grep -q toolsetsExclude "$CONFIG" || false
  run "$SCRIPT" off cluster-ops
  grep -qxF 'toolsets = []' "$CONFIG"
  [[ "$output" == *"dotfiles toolsets: on: none"* ]] || false
}

@test "off on a machine still on opsTools = true keeps the other sets on" {
  printf 'opsTools = true\n' >> "$CONFIG"
  run "$SCRIPT" off containers
  [ "$status" -eq 0 ]
  grep -qxF 'toolsets = ["cluster-ops", "infra-as-code", "cloud", "voice", "browser-automation", "agent-tooling"]' "$CONFIG"
}

@test "off --uninstall removes the installed formulae, then the tap nothing uses" {
  printf 'toolsets = ["cluster-ops", "infra-as-code"]\n' >> "$CONFIG"
  run "$SCRIPT" off talosctl ansible --uninstall
  [ "$status" -eq 0 ]
  grep -qxF 'toolsets = ["cluster-ops", "infra-as-code"]' "$CONFIG"
  grep -qxF 'toolsetsExclude = ["talosctl", "ansible"]' "$CONFIG"
  grep -qxF "brew uninstall siderolabs/tap/talosctl" "$HOME/calls"
  grep -qxF "brew uninstall ansible" "$HOME/calls"
  grep -qxF "brew untap siderolabs/tap" "$HOME/calls"
  ! grep -q -e omnictl -e helm "$HOME/calls" || false
  [ "$(cat "$HOME/formulae")" = helm ]
  [[ "$output" == *"brew autoremove"* ]] || false
}

@test "off --uninstall keeps a tap another installed tool still uses" {
  printf 'toolsets = ["cluster-ops"]\n' >> "$CONFIG"
  printf 'siderolabs/tap/omnictl\n' >> "$HOME/formulae"
  run "$SCRIPT" off talosctl --uninstall
  [ "$status" -eq 0 ]
  grep -qxF "brew uninstall siderolabs/tap/talosctl" "$HOME/calls"
  ! grep -q untap "$HOME/calls" || false
}

@test "off --uninstall removes a set's casks with --cask, and only this OS's packages" {
  printf 'toolsets = ["voice"]\n' >> "$CONFIG"
  printf 'ffmpeg\n' >> "$HOME/formulae"
  printf 'voiceink\n' > "$HOME/casks"
  run "$SCRIPT" off voice --uninstall
  [ "$status" -eq 0 ]
  grep -qxF "brew uninstall ffmpeg" "$HOME/calls"
  grep -qxF "brew uninstall --cask voiceink" "$HOME/calls"
  ! grep -q -e pulseaudio -e whisper "$HOME/calls" || false
  [[ "$output" != *"nothing from pulseaudio"* ]] || false
  [ ! -s "$HOME/casks" ]
}

@test "on a tool with no Homebrew packages runs a full apply" {
  run "$SCRIPT" on treehouse
  [ "$status" -eq 0 ]
  grep -qxF 'toolsets = ["agent-tooling"]' "$CONFIG"
  grep -qxF 'toolsetsExclude = ["no-mistakes", "gh-axi", "tasks-axi", "quota-axi", "lavish-axi"]' "$CONFIG"
  grep -qxF "chezmoi apply" "$HOME/calls"
}

@test "app sets show with their apps and the workstationApps state" {
  printf 'workstationApps = ["codex", "blender"]\n' >> "$CONFIG"
  run "$SCRIPT" status
  [ "$status" -eq 0 ]
  [[ "$output" == *"agents             on   Coding agents and the Herdr workspace they run in (apps)"* ]] || false
  [[ "$output" == *"  codex            on   Codex CLI; dotfiles apps list shows how it installs here"* ]] || false
  [[ "$output" == *"  claude-code      off  Claude Code CLI;"* ]] || false
  [[ "$output" == *"desktop-chat       off  "* ]] || false
  run "$SCRIPT" list
  [[ "$output" == *"agents             Coding agents and the Herdr workspace they run in (group of 7 apps)"$'\n'"  herdr-cli        Herdr terminal workspace (CLI) [workstation app, on by default]"* ]] || false
  [[ "$output" == *"streaming          Stream games and the desktop to other devices (one app)"* ]] || false
}

@test "on and off take app sets and apps, through dotfiles apps, alongside tool sets" {
  printf 'workstationApps = ["codex"]\n' >> "$CONFIG"
  run "$SCRIPT" on creative cloud
  [ "$status" -eq 0 ] || { echo "$output"; false; }
  grep -qxF 'workstationApps = ["codex", "blender", "comfyui"]' "$CONFIG"
  grep -qxF 'toolsets = ["cloud"]' "$CONFIG"
  # dotfiles apps enable ran the one apply.
  [ "$(grep -c '^chezmoi apply' "$HOME/calls")" -eq 1 ]
  run "$SCRIPT" off comfyui codex
  [ "$status" -eq 0 ]
  grep -qxF 'workstationApps = ["blender"]' "$CONFIG"
  grep -qxF 'toolsets = ["cloud"]' "$CONFIG"
  [[ "$output" == *"nothing was uninstalled"* ]] || false
}

@test "unknown names and commands exit 2 and change nothing" {
  printf 'toolsets = ["talos"]\n' >> "$CONFIG"
  cp "$CONFIG" "$HOME/before"
  run "$SCRIPT" on cluster-ops bogus
  [ "$status" -eq 2 ]
  run "$SCRIPT" off
  [ "$status" -eq 2 ]
  run "$SCRIPT" frob
  [ "$status" -eq 2 ]
  cmp "$HOME/before" "$CONFIG"
  [ ! -e "$HOME/calls" ]
}

@test "unknown names already in the config are kept, in toolsets and toolsetsExclude" {
  printf 'toolsets = ["future", "talos"]\ntoolsetsExclude = ["gone"]\n' >> "$CONFIG"
  run "$SCRIPT" on kubectl
  [ "$status" -eq 0 ]
  grep -qxF 'toolsets = ["cluster-ops", "future"]' "$CONFIG"
  grep -qxF 'toolsetsExclude = ["helm", "argocd", "gone"]' "$CONFIG"
}

@test "with no chezmoi config, on asks for chezmoi init first" {
  rm "$CONFIG"
  run "$SCRIPT" on kubernetes
  [ "$status" -eq 1 ]
  [[ "$output" == *"run chezmoi init first"* ]] || false
  [ ! -e "$CONFIG" ]
}

@test "without chezmoi it never reads lib/ from the current directory" {
  unset TOOLSETS_REPO
  rm "$HOME/bin/chezmoi"
  mkdir -p "$HOME/planted/lib"
  printf 'evil  planted\n' > "$HOME/planted/lib/toolsets.txt"
  printf '#!/bin/sh\necho PLANTED-RAN\n' > "$HOME/planted/lib/toml-set.sh"
  chmod +x "$HOME/planted/lib/toml-set.sh"
  run env PATH="$HOME/bin:/usr/bin:/bin" "$BASH" -c 'cd "$1" && "$2" "$3" status' _ "$HOME/planted" "$BASH" "$SCRIPT"
  [ "$status" -eq 1 ]
  [[ "$output" == *'chezmoi not found'* ]] || false
  [[ "$output" != *PLANTED-RAN* ]] || false
  [[ "$output" != *evil* ]] || false
}

@test "dotfiles toolsets runs it; the old name toolsets still does, for one release, and says so on stderr" {
  bats_require_minimum_version 1.5.0 # run --separate-stderr
  local bin="$REPO/home/dot_local/bin"
  run --separate-stderr "$SCRIPT" list
  [ "$status" -eq 0 ]
  local want="$output"
  run --separate-stderr "$bin/executable_dotfiles" toolsets list
  [ "$status" -eq 0 ]
  [ "$output" = "$want" ]
  [ -z "$stderr" ]
  run --separate-stderr "$bin/executable_toolsets" list
  [ "$status" -eq 0 ]
  [ "$output" = "$want" ]
  [ "$stderr" = "toolsets: deprecated, and gone in the next release; use: dotfiles toolsets list" ]
  run --separate-stderr "$bin/executable_toolsets" bogus
  [ "$status" -eq 2 ]
}
