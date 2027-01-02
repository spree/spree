---
description: Remove what a finished branch leaves behind — dev servers, databases, worktree, local and remote branches, and the Rex session. Run it without being asked once the branch's pull request has merged and the session has nothing left to do.
---

Clean up after finished work. Branches: $ARGUMENTS (default: the current
branch, plus any other branch this session created a worktree for).

`pnpm wt:cleanup` does the removal. It checks every branch first and removes
nothing unless each one has a merged pull request and no work that exists only
in the worktree, in its `storefront/` clone or on the branches. Never do its
steps by hand to get around a refusal.

Do not run this in a cloud session (`CLAUDE_CODE_REMOTE=true`): it has no
worktree, and its container is discarded anyway. Say so and stop.

## When to run it unasked

Run it without asking when the pull request has merged and none of these is
true. Otherwise, name what is left in one or two lines, offer `/cleanup`, and
stop.

- The user has asked for something that is not finished, or has not answered a
  question.
- You recommended a follow-up or a next step, in a report or in the
  conversation, and the user has neither had it done nor turned it down.
- A review finding, a failing check or a plan step is still open.
- Another pull request from this session is still open, including one on
  `spree/storefront` or `spree/spree-starter`.
- Steps remain after the merge, such as the later phases of `/release`.
- A background command or an agent is still running, other than dev servers.
- The user is testing in this worktree, or asked to keep it.

A person testing the merged work in QA is not a reason to wait: they test
`main`.

## 1. Update main

Skip this when it already ran for this merge, or when nothing was merged. It
pulls `main` in the main checkout and rebuilds the template database when the
merge changed migrations or seeds. A rebuild takes about five minutes, so allow
ten:

```bash
pnpm wt:update-main
```

If it fails, report the error and go on: the cleanup does not depend on it.
Never stash, reset or switch branches in the main checkout to make it pass.

## 2. Prepare to close the Rex session

Only when a Rex skill is among this session's available skills: load it now and
find the command that closes this session. Step 4 needs it when the skill's
files may be gone. Without the skill, skip every mention of Rex below.

## 3. Tell the user

In one or two lines, name the branches you are about to remove, and say that the
Rex session will close. This is the last message they are sure to see: removing
the worktree can end the session.

## 4. Remove everything

Run one command. The worktree is this session's working directory, so a second
command may have nowhere to run:

```bash
pnpm wt:cleanup <branch> [<branch>...] && <close the Rex session>
```

Leave out the part after `&&` without the Rex skill. The `&&` keeps the session
open when something fails, so the user can read the error.

## If it refuses or fails

- **"Nothing was removed":** report each reason. Do not commit, push, stash or
  delete anything to make a check pass.
- **The user wants to drop the work anyway:** list what would be lost (the
  uncommitted files, the unmerged commits, the open pull request that would
  close) and ask. Only after they agree to that list, run it again with
  `--discard`. Never use `--discard` when you run this command unasked.
- **It stopped part-way:** report the error. When it is a database still in use,
  name what is connected to it. Running the command again from the main checkout
  with the branch name picks up where it stopped.
