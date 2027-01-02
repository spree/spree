---
description: Review, security-review, autofix, open and monitor a pull request for the current branch.
---

Take the current branch from finished work to an open, monitored pull request
on `spree/spree`, in one uninterrupted run. Run the steps in order and skip
none because the change looks small. A pre-tool hook blocks `gh pr create`
until steps 1–3 have run on the branch's `HEAD` and that commit is pushed.

Never run this on `main`: branch first (`feat/`, `fix/` or `chore/`). Commit any
uncommitted work before step 1 so the reviews see it.

If the branch builds any part of a plan in `docs/plans/`, or changes what one
says, the plan file is updated on this branch before step 1: its status, what
was built, and where the code differs from the design. It never waits for a
later pull request.

Check the documentation and the agent skills before step 1 too, as AGENTS.md
"General rules" says. List what the branch adds, changes or removes that a
developer, a merchant or an agent can notice, from
`git diff origin/main...HEAD`, and search for each in the documentation
folders that rule names and in a current copy of `spree/agent-skills`. Commit
the documentation changes on this branch, so the reviews see them. When a skill
needs a change, step 4 opens its pull request. Name both results in the pull
request description: what was updated, or that nothing needed it.

## Run it end to end

- `/code-review` and `/security-review` are sub-steps, not the end of this
  command. Each one ends with its own report (`/code-review` through
  `ReportFindings`). That report is input for the next step. Do not end the
  turn, summarize or wait for the user after it. Go straight on to the next
  step.
- A review that runs in the background ends your turn while you wait. When its
  result arrives, resume at the next step. Do not repeat the review's report
  to the user as your reply.
- This command has one closing message: the final report below. It holds the
  pull request URL, or the reason there is none.
- Fix every finding yourself. Do not ask which ones to fix and do not ask
  before you commit, push or open the pull request.
- Reject a finding only when it is wrong: a false positive, already handled,
  or outside this branch's diff. Note a one-line reason for the final report.
- Stop early only for something you cannot fix: a test failure you cannot
  resolve, a fix that needs a product decision, or a permission error. Report
  it, and leave the pull request unopened.

## 1. Code review

Run `/code-review high --fix` on the branch. Apply any findings the `--fix` pass left
unapplied. Re-run `pnpm test:changed`, fix what fails, then commit with a
`Fix: ` message.

## 2. Security review

Run `/security-review` in a subagent, never in this conversation. Start one
`general-purpose` agent with this prompt:

> Run the `/security-review` skill on the current branch and reply with its
> full report.

The skill tells whoever runs it that the final reply must be the report and
nothing else. Loaded here, that instruction ends this command at the report.
In a subagent it only shapes the subagent's reply.

The report is input, not the end. The skill only reports, so fix every
confirmed finding yourself. Re-run `pnpm test:changed`, fix what fails, then
commit. With no findings, go straight to step 3.

If step 2 changed code, run `/code-review --fix` once more on those fixes only,
and apply any finding it leaves unapplied. Re-run `pnpm test:changed`, fix what
fails, then commit. Then go to step 3. Do not loop further: two rounds are
enough.

## 3. Record the reviewed commit

With the working tree clean:

```bash
git rev-parse HEAD > "$(git rev-parse --absolute-git-dir)/claude-reviewed"
```

Any later commit makes this stale; go back to step 1 before opening the PR.

## 4. Open the pull request

Push the branch in one command, then open the PR in another with
`gh pr create --repo spree/spree --base main --head <branch>`. `--head` tells
the hook which worktree's review to check, so this works even when the session
started in another checkout. Keep `--head` before a multi-line `--body`, or
pass the body with `--body-file`. Follow AGENTS.md "Git" for the title and
body. When a Linear issue exists, end the title with its id in parentheses
and add `Fixes V-1234` on its own line in the body, so the merge moves it to
QA. When more pull requests will follow for the same issue, use
`Part of V-1234` and leave the id out of the title. A plan's GitHub issue is
always `Part of #NNNN`, because it stays open for testing; `Closes #NNNN` is
for an ordinary bug report. Do not open a Linear issue just to have an id for
the pull request.

When a skill needs a change, open its pull request now, before step 5: from a
branch in a copy of `spree/agent-skills` outside this worktree, with
`gh pr create --repo spree/agent-skills --head <its branch>` on one line and
the description in `--body-file`. Link this pull request in it, say that it
merges after this one, and add its link to this pull request's description. In
a release, leave this to phase 4 of `/release`: there the skills merge and are
tagged first.

## 5. Monitor it

Run `/autofix-pr` to watch CI, Mintlify and review comments, fix what comes
back, and push each round as its own commit. It stops and reports when
something needs the user: a required review, a failing check it cannot
reproduce, a permission error.

## 6. Wait for the merge

Skip this step in a cloud session, or when the pull request is already merged
or closed.

Before the final report, start this as a background command, with the longest
timeout the tool allows and the pull request's number in place of `<pr>`:

```bash
until gh pr view <pr> --repo spree/spree --json state --jq .state | grep -qE 'MERGED|CLOSED'; do sleep 120; done
```

Then give the final report. The command wakes the session later:

- **Merged:** run `pnpm wt:update-main` with a ten-minute timeout, then follow "When to run it unasked" in `/cleanup`.
- **Closed without a merge:** say so and stop. Remove nothing.
- **Timed out:** start it again, without a message to the user.

## Final report

The PR URL, the agent skills pull request if there is one, what was updated in
the documentation, the review findings fixed, the findings skipped with their
reasons, and the check and review state when monitoring stopped.
