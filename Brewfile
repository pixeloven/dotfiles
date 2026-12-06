# Apps
if OS.mac?
  cask "ghostty"
end
cask "font-jetbrains-mono"
cask "font-jetbrains-mono-nerd-font"
cask "1password-cli"

# CLI
brew "chezmoi"
brew "bat"
brew "git-delta"
brew "git-lfs"
brew "glow"
brew "jq"
brew "gh"
brew "tmux"
brew "uv"
brew "node"

# Shell (zsh): prompt, suggestions, search, completion menu, smart cd, ls, Node
brew "starship"
brew "zsh-autosuggestions"
brew "zsh-syntax-highlighting"
brew "fzf"
brew "fzf-tab"
brew "fd"
brew "zoxide"
brew "eza"
brew "fnm"

# Dev tooling for this repo and the validation pipeline
brew "bats-core"
brew "shellcheck"
brew "actionlint"
brew "gitleaks"

# Linux only: clipboard helpers for herdr when the terminal ignores OSC 52 (Ptyxis/VTE)
if OS.linux?
  brew "wl-clipboard"
  brew "xclip"
end

# Optional tools from lib/toolsets.txt, only the ones chezmoi init's toolsets answer turns on, less
# toolsetsExclude (any OS); the brew-bundle script resolves them (home/.chezmoitemplates/toolsets-tools)
# and passes their names as HOMEBREW_DOTFILES_TOOLS=kubectl,ffmpeg, and `all` lists every tool
# (bin/drift uses it). Unknown names are ignored, and so is a tool with no Homebrew packages (its set's
# own script installs it). A cask:<name> entry is a cask, and an @darwin or @linux suffix keeps an entry
# to that OS. docker is the CLI only; RUNBOOK section 9a has the podman-socket option for a distrobox.
# terraform comes from HashiCorp's tap (not in homebrew-core: BUSL licence). voice is VoiceInk (macOS
# push-to-talk), ffmpeg (the alerts' lead-in silence) and, on Linux, paplay/parecord (pulseaudio) and
# whisper.cpp for spoken alerts and `dictate` (RUNBOOK sections 4 and 5); their models come from
# lib/voice-models.sh at apply.
wanted = ENV.fetch("HOMEBREW_DOTFILES_TOOLS", "").split(",")
os = OS.mac? ? "darwin" : "linux"
picked = File.readlines(File.join(__dir__, "lib/toolsets.txt")).filter_map do |line|
  next if line.strip.start_with?("#")
  kind, _set, tool, packages = line.split("|").map(&:strip)
  packages.to_s.split if kind == "tool" && (wanted.include?("all") || wanted.include?(tool))
end.flatten.filter_map do |entry|
  name, only = entry.match(/\A(.+)@(darwin|linux)\z/)&.captures || [entry, nil]
  name unless only && only != os
end
casks, formulae = picked.partition { |e| e.start_with?("cask:") }
formulae.filter_map { |f| f.split("/")[0, 2].join("/") if f.count("/") == 2 }.uniq.each { |t| tap t }
formulae.each { |f| brew f }
casks.each { |c| cask c.delete_prefix("cask:") }
