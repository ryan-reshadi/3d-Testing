# Agent notes

Guidance for AI/coding agents working in this Godot project. Read this before making changes.

## Commit each feature as it lands

- Commit as you go: when a feature or fix is finished **and verified**, commit it before starting the next one. Do not leave finished work sitting in the working tree.
- One logical change per commit. If a session touches unrelated things, split them into separate commits instead of one "misc" commit.
- Stage only the files that belong to that change (`git add path/to/file`), not `git add -A` by default.
- If the workspace is not a repository yet, initialize it once (`git init`) before the first commit.

## Write meaningful commit messages

- Subject line: imperative mood, no trailing period, roughly 50–72 characters.
  - Good: `Add sprint stamina drain to PlayerController`
  - Good: `Fix player falling through the level after respawn`
  - Bad: `update`, `fixes`, `wip`, `changes`, `more work`
- Add a body when the *why* is not obvious from the subject: blank line after the subject, then what changed and what it fixes, wrapped at 72 columns.
- Name the affected scene or script when it helps someone find the code (`HUD`, `scenes/hud.tscn`, `player.gd`).
- Never mix a refactor with a behavior change in one commit; reviewers cannot tell which part caused a regression.

Example:

```
Add jump buffering to player controller

Space pressed up to 100 ms before landing now triggers the jump,
so inputs near the ground are no longer dropped.
```

## Keep the project compiling

Commit only states that load. Before each commit:

- If the Godot binary is on `PATH`, boot the project headlessly and read the output for script/scene errors:
  `godot --headless --path . --quit-after 2`
- To parse a changed script without running the game:
  `godot --headless --path . --check-only --script res://path/to/script.gd`
- Fix every parse/resource error before committing. Never commit "it will be fixed next commit".

## Files that must stay correct

- Never commit the `.godot/` import cache or `/android/` exports. They are ignored in `.gitignore`; do not force-add them with `git add -f`.
- Commit `.tscn` / `.tres` files together with the assets they reference and those assets' `.import` sidecars. A scene pointing at a missing resource fails to load.
- Do not hand-edit `uid://` values or node `id=` attributes in `.tscn` / `.tres` files. Edit scenes in the Godot editor.
- Keep `project.godot` edits to real settings; the file is engine configuration, not a scratchpad.
- If a scene or resource file conflicts during a merge, reopen it in the editor and resolve it there rather than pasting conflicting hunks together.

## This file

`AGENTS.md` is plain documentation. Godot's importer ignores Markdown (it is not an importable resource) and nothing in `project.godot` references it, so creating or editing it does not affect the build or compilation. Do not add it as an autoload or load it from game code.
