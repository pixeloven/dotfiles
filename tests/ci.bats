#!/usr/bin/env bats
# Bug: lint and secrets were cancelled with no log on main and on pull requests, because no GitHub
# hosted macOS arm64 runner picked them up while that pool was short of capacity. Neither job needs
# macOS, so both must run on a Linux runner.

REPO="$BATS_TEST_DIRNAME/.."

setup() { TMP="$(mktemp -d)"; }
teardown() { rm -rf "$TMP"; }

runs_on() { # <job> : the runner label ci.yml gives the job, read as YAML
  chezmoi --source "$REPO" --config "$TMP/none.toml" execute-template \
    "{{ index (include \"$REPO/.github/workflows/ci.yml\" | fromYaml) \"jobs\" \"$1\" \"runs-on\" }}"
}

@test "ci runs lint on a Linux runner" {
  run runs_on lint
  [ "$status" -eq 0 ]
  [[ "$output" == ubuntu-* ]] || { echo "lint runs on: $output"; false; }
}

@test "ci runs the secrets scan on a Linux runner" {
  run runs_on secrets
  [ "$status" -eq 0 ]
  [[ "$output" == ubuntu-* ]] || { echo "secrets runs on: $output"; false; }
}

# Bug: ci ran on every branch push and on the pull request too, so each version of a pull request ran
# every job twice, and one cancelled push copy kept a passing pull request from merging. Main requires
# these checks by name, so the pull request trigger takes no filter: a pull request it left out could
# never merge.
@test "a pull request's version runs ci once: on every pull request, not on its branch's push" {
  run chezmoi --source "$REPO" --config "$TMP/none.toml" execute-template \
    "{{ index (include \"$REPO/.github/workflows/ci.yml\" | fromYaml) \"on\" | toJson }}"
  [ "$status" -eq 0 ]
  jq -e 'has("pull_request") and .pull_request == null and .push.branches == ["main"]' <<<"$output" || { echo "ci runs on: $output"; false; }
}
