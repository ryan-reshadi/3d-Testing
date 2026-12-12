# Keep exit status in the one-pass verifier

**Status:** implemented 2026-12-12 · **Severity:** S3 · **Confidence:** confirmed · **Effort:** S

**As built:** `tests/run_all.sh` captures `IMPORT=$?` and `BOOT=$?` on the line after each
engine call and fails the run on either, keeping the log grep as a second signal. The
verification command below was not run with `/bin/false`: the script's remaining steps open
windows, so the change was checked by reading and by running the headless steps directly.

## Problem

The single command the README names as the whole verification (`bash tests/run_all.sh`) can end
in `ALL_GREEN` when the import or the boot step failed. Those two steps never keep Godot's exit
status; they only grep the log for a few error lines, and the status they print is the status of
the `if` statement, so it always reads `0`.

## Evidence

- `tests/run_all.sh:17-20`:

  ```
  "$GODOT" --headless --path . --import > tests/logs/all_import.log 2>&1
  IMP_ERR=$(grep -E "SCRIPT ERROR|Parse Error|^ERROR:" tests/logs/all_import.log | grep -vE "resources still in use" || true)
  if [ -n "$IMP_ERR" ]; then echo "$IMP_ERR"; FAIL=1; fi
  echo "import exit=$?"
  ```

  `$?` there is the status of the `if`/`[ -n ... ]` statement, not of `$GODOT`; the engine's
  status is never captured.
- `tests/run_all.sh:23-26` — the same shape for the boot step (`--quit-after 300`): only
  `BOOT_ERR` decides, and the printed status is not the engine's.
- Every later step does it correctly: `SUITE=$?` (`:33`), `MATCHRUN=$?` (`:40`), `NET=$?`,
  `INPUT=$?`, and each sets `FAIL=1`.
- Consequence: an import that aborts without printing one of those three patterns (a crash, a
  locked project, a missing binary) still exits the script 0 with `ALL_GREEN`.

## Desired behaviour

A step that fails makes the run print `FAILURES_PRESENT` and exit non-zero, whatever the log
looks like; a healthy tree still prints `ALL_GREEN`.

## Approach

Capture the status on the same line group, as the later steps do:

```bash
"$GODOT" --headless --path . --import > tests/logs/all_import.log 2>&1
IMPORT=$?
[ $IMPORT -ne 0 ] && FAIL=1
echo "import exit=$IMPORT"
```

Keep the log grep as an additional signal (it catches error lines from a step that still exits
0). Do the same for the boot step. The harness already sets `set -uo pipefail`; it is not
`-e` on purpose, so each step can report and continue - keep that.

Rejected alternative: *`set -e`.* It would stop at the first failure and lose the rest of the
report the user is waiting for.

## Risks and rollback

A step that legitimately exits non-zero today (a known-flaky capture) would start failing the
run; run the script once before and once after to compare. Rollback is the commit revert.

## Verification

```bash
bash -n tests/run_all.sh
bash tests/run_all.sh                  # must still end in ALL_GREEN on a healthy tree
GODOT=/bin/false bash tests/run_all.sh # must print FAILURES_PRESENT and exit non-zero
```

The second command is a deliberate injection run outside the commit; do not stage it.

## Out of scope

- Adding new verification steps, or making the display-bound captures headless.
- The tolerated "resources still in use" exit warnings, which the harness filters on purpose.

## Open questions

- None.
