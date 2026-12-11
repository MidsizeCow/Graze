# Contributing to Graze

Thanks for helping. Graze has one maintainer, so here's how it works.

## Bug reports

Bug reports are welcome. Please use the **Bug report** template: it asks for what's needed to
reproduce the problem (versions, GPU, steps, and what you already toggled off).

## Pull requests

- **Pull requests are treated as proposals.** The maintainer may rewrite a fix to match the
  codebase's style and structure instead of merging it as-is. You're always credited: a
  `Co-authored-by` line in the commit, and a mention in the changelog.
- **New features: open an issue first.** Feature PRs without a linked issue may be closed.
- **Say how you tested it.** Every PR must say what was tested, in which Godot version, and on
  what GPU and OS. AI-assisted PRs are fine if they were actually run and tested.
- **Tests must pass.** Nothing is merged unless `bash tests/run_all.sh` prints `ALL PASS`,
  including the look baselines (they fail above 2% changed pixels). Set `GODOT` to your Godot 4.7
  console executable if `godot` isn't on your PATH.

## No guarantees

The project is provided as-is. There's no guaranteed response time for issues or PRs.
