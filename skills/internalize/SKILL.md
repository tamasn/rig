---
name: internalize
description: Switch the hub's durable docs back to internal mode — deactivate, scaffold or import, delete the mode file.
model: inherit
---

# /rig:internalize

Per `mechanics/external-docs.md` §Switching: run Deactivate (this system's wiring only);
offer export-out if documented, else scaffold empty sink skeletons per `mechanics/hub.md`;
delete `specs/system/external-docs.md` last (its absence is what flips the mode). Warn
plainly: import is best-effort, not byte-exact — externally accumulated knowledge not
exported stays behind.
