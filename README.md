# How to use this spec with Claude Code

1. Create an empty folder for the project and copy everything from this pack into it
   (`CLAUDE.md` at the root, the rest in `docs/`).
2. `git init` and make a first commit.
3. Open Claude Code in that folder and paste the kickoff prompt below.
4. After each phase, open `docs/PROGRESS.md` → "What you can see now" to check the result yourself,
   then paste the "next phase" prompt.

## Kickoff prompt (paste once)
```
Read CLAUDE.md, docs/SPEC.md and docs/ROADMAP.md fully before doing anything.
Then summarise back to me in 10 bullet points what you're building and flag anything in the spec
you think is wrong, risky or ambiguous. Wait for my go-ahead before writing code.
```

## Start a phase
```
Implement Phase <N> from docs/ROADMAP.md, task by task in order.
Follow the workflow in CLAUDE.md exactly: update docs/PROGRESS.md after every task,
run `make check` before marking anything done, and record any deviations in docs/DECISIONS.md.
Stop at the phase's demo checkpoint and tell me exactly how to see it.
```

## Resume after a break
```
Read docs/PROGRESS.md and continue from the first task that isn't ✅.
```

## When something feels off
```
Stop. Re-read SPEC §<section>. Explain how the current implementation differs from the spec and
propose a fix before changing code.
```

Tips
- Use plan mode (Shift+Tab) for Phase 8 tasks; they are the most intricate.
- Commit after every task so you can roll back cleanly.
- Don't skip the synthetic ground-truth tests (SPEC §16.3). They are how you'll know the models work.
