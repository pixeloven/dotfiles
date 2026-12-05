#!/bin/sh
# Git LFS filters (filter.lfs.*) in ~/.gitconfig, where git-lfs is installed (Brewfile).
# Runs on every apply, so a run without git-lfs (e.g. on the Bazzite host) is never recorded as done.
set -eu
command -v git-lfs >/dev/null 2>&1 || exit 0
git lfs install --skip-repo >/dev/null
