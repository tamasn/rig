---
name: docs-bootstrap
description: Seed a repo's differential docs — analyze the codebase, elicit decisions, gotchas, and glossary from the user.
argument-hint: "[repo-key]"
model: inherit
---

# /rig:docs-bootstrap

For a repo with empty `architecture/`: analyze the codebase (delegate the reading per
`core/delegation.md`), then elicit — never invent — the differential layer
(`core/knowledge.md`): initial decisions (why is it built this way), known gotchas, and
glossary terms the code can't define. Write intent docs for the areas where code cannot
express the why. Generate the code-derived indexes (`navigation.md`, `test-exemplars.md`)
from analysis. Entry files per `mechanics/hub.md` §Entry sinks with writer `bootstrap`. When the
differential layer has no source (no human holds the why — synthetic or inherited code),
record that explicitly: one `decisions/` entry stating "differential layer: no source, <date>"
— so a later audit can tell not-yet-elicited from nothing-to-say.
External mode: route each entry by audience instead
(`mechanics/external-docs.md` §The two seams); code-derived indexes stay in-hub.
