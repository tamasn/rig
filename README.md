# rig

rig is a Claude Code plugin that lets one engineer drive AI agents across many git repositories,
from several machines, and get work that is reviewed, recorded and resumable.

- **Task state survives the machine.** Each task keeps its record in a hub, so any session on any
  machine can pick it up where the last one stopped.
- **Nothing lands unreviewed.** Every change passes an independent review and a verification gate
  before it reaches shared state.
- **Lessons outlive the session.** What a task learned is captured where the next task in that
  area will read it.
- **The agent targets the right repo.** Repos are grouped in a hub with a manifest, and git
  operations confirm the tree before they act.

## What it ships

- **The task loop**: `/rig:work` drives gather, change, review, propagate and close. Use
  `/rig:task`, `/rig:task-draft`, `/rig:task-done`, `/rig:task-abandon` and
  `/rig:from-feature-step` around it.
- **Features**: `/rig:feature-kickoff` and `/rig:feature-status`, for work that spans repos.
- **Hubs and docs**: `/rig:hub-bootstrap`, `/rig:project-bootstrap`, `/rig:hub-attach-repo`,
  `/rig:hub-sync`, `/rig:docs-bootstrap`, `/rig:docs-audit` and `/rig:docs-repair`.
- **Utilities**: `/rig:grill`, `/rig:brainstorm`, `/rig:peer-review`, `/rig:handoff`,
  `/rig:wrap-up`, `/rig:adhoc-debug` and `/rig:task-retro`.
- **Guards**: Claude Code hooks and git hooks that enforce what the rules say, such as a leak gate
  for shared repos and a verification gate before a push.

## Requirements

Claude Code, git 2.54 or later, `jq` and `python3`.

## Install

See [INSTALL.md](INSTALL.md). To upgrade, see [UPGRADE.md](UPGRADE.md). To contribute, see
[CONTRIBUTING.md](CONTRIBUTING.md).

## License

MIT. See [LICENSE](LICENSE).
