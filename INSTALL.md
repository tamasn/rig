# Installing rig

rig is distributed through the `tamasn/claude-plugins` marketplace, on two channels:

- **prod**: tagged releases that have passed every release gate. The marketplace is named
  `tamasn`.
- **dev**: every change as soon as it is published, before the release gates run. The marketplace
  is named `tamasn-dev`.

Pick one channel per machine.

## Prod

```bash
claude plugin marketplace add tamasn/claude-plugins
claude plugin install rig@tamasn
```

## Dev

```bash
claude plugin marketplace add tamasn/claude-plugins#dev
claude plugin install rig@tamasn-dev
```

## First steps

Start a new session after installing. Then set up a hub:

- `/rig:project-bootstrap` for a single repository: a hub of one.
- `/rig:hub-bootstrap` for a hub over several repositories, then `/rig:hub-attach-repo` for each
  one.

Then start work with `/rig:task` or `/rig:work`.
