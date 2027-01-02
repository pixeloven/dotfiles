Merging: follow the alignment and risk/complexity rule in CONTRIBUTING.md (Merging).

Adding a feature: decide whether it belongs in core's base or in a pack with the rule in CONTRIBUTING.md ("What belongs in core") before you write it.

Pushing: push with `git -c core.hooksPath=.githooks push`, never `--no-verify`, so the fence's pre-push hook runs even in a clone that never enabled it. Quote the `word-list scan` line it prints in the pull request, whether the scan ran or not; no such line means the hook did not run (CONTRIBUTING.md, The fence).
