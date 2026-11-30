---
name: externalize
description: Switch the hub's durable docs to external mode — user-supplied contract, activation verified, in-hub durable content removed after confirmation.
model: inherit
---

# /rig:externalize

Per `mechanics/external-docs.md` §Switching: the user supplies the `external-docs.md`
prose (do not proceed until it exists, is non-empty, and documents the required capability
set — report gaps against the contract); run and verify Activation; classify each decision
and gotcha of the hub tier and the hub's own tier with the user (same §Switching), keeping
hub-workflow entries out of both migrate-in and removal and moving the hub's own tier's
into `specs/system/`; offer migrate-in if documented; then, after explicit confirmation,
remove the in-hub durable content — glob-minus-carve-outs, never a fixed file list (the
carve-outs of `mechanics/external-docs.md` §Never externalized stay). Git history is the
safety net; say so in the confirmation.
