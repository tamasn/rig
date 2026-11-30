---
name: from-feature-step
description: Intake a unit of work from a feature roadmap step — single- or multi-repo; the single step-intake verb.
argument-hint: "<feature-ref>#<step-ref> [auto]"
model: inherit
---

# /rig:from-feature-step

1. Resolve the feature and step (`mechanics/ids.md`; ambiguous → ask). Read the feature's
   Vision (condensed), the step's text, and `## Specification` for constraints.
2. **Verify the step's premises** — open every file the step characterizes; a roadmap
   instruction can be stale, and executing it verbatim can recreate the defect it names.
   Material drift → stop and show the user before promoting.
3. Check for an existing draft/task for this step (`Source:` match) — resume it, never
   mint a duplicate.
4. **Orient** — print three paragraphs: the feature (from its Vision); its status, done and
   outstanding, from the roadmap's step `Status` bullets; the step as verified in
   step 2, naming any drift. The user must see these, on a resume too — not a recap. They are
   the turn's last text: stop, and continue on the reply. Under `auto`, print and continue.
5. Promote one task per affected repo (`core/loop.md` §Intake), `Source:
   feature-step:<FEAT-ID>#<STEP-ID>`, branch per each repo's policy (`core/loop.md`
   §Branch naming). Multi-repo: honor the feature's `Repos:` merge order; provision
   worktrees (`mechanics/hub.md` §Worktrees) if parallel sessions are intended — a `direct`
   tree gets its task worktree at Change regardless (`core/git.md` §Direct landing).
6. Link task(s) to the step (`mechanics/features.md` §Task linking); hand off to `/rig:work`.
