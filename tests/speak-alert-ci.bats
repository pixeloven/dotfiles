#!/usr/bin/env bats
# The phrase dry run must never call `say` (it can hang on headless CI runners).

SCRIPT="$BATS_TEST_DIRNAME/../home/dot_claude/hooks/executable_speak-alert.sh"

@test "phrase dry run never calls say" {
  export HOME="$BATS_TEST_TMPDIR"
  mkdir "$HOME/bin"
  printf '%s\n' '#!/bin/sh' 'touch "$HOME/say-called"' > "$HOME/bin/say"
  chmod +x "$HOME/bin/say"
  run env -u FM_TASK_ID PATH="$HOME/bin:$PATH" CLAUDE_CODE_ENTRYPOINT=cli \
    SPEAK_ALERT_ENGINE=say SPEAK_ALERT_DRY_RUN=1 "$SCRIPT" stop <<<'{"cwd":"/x/y"}'
  [ "$status" -eq 0 ]
  [ "$output" = "All done. Ready for you." ]
  [ ! -e "$HOME/say-called" ]
}
