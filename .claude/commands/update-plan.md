Update an existing plan document.

Instructions: $ARGUMENTS

1. List all plans in `docs/plans/` (excluding `_template.md`)
2. Identify the relevant plan based on the instructions
3. Read the current plan content
4. Apply the requested changes while preserving the document structure
5. **Resolve open questions interactively before finishing** — see below
6. Update the `Last updated` date
7. If status changed, update the plan's status accordingly
8. **Mirror the change to the plan's trackers** — see below
9. **Commit the update with the code it describes.** When the plan changes
   because of work on a branch, the edit belongs in that branch's pull
   request. Do not open a separate one for it (see "Tracking the plan in
   Linear and GitHub" in `/project:create-plan`)

## Resolving open questions (required)

Never leave a plan sitting on unresolved open questions after an edit. Before
finishing, check the plan's **Open Questions** section and use the
`AskUserQuestion` tool to settle anything the author can decide now — both
questions that were already there and any your changes introduced.

- Ask them **together in one call** where possible (the tool takes up to 4
  questions), so the author sees the whole decision surface at once.
- For each question give **2–4 concrete options**, not an open prompt. Lead with
  your recommendation and mark it `(Recommended)`.
- Use the `preview` field to show the actual shape of each option — the code,
  the config, or the schema it implies.
- State the **cost** of each option in its description, not just what it does.

Then fold the answers back into the plan:

- Move each resolved question out of **Open Questions** into **Key Decisions**,
  phrased as a decision with its date and the reasoning that settled it.
- Record any **accepted trade-off** explicitly, and if it constrains how other
  code must be written, add it to **Constraints on Current Work**.
- Leave **Open Questions** holding only genuinely deferred items, each with a
  note on what would unblock it.
- If the last blocking question is now settled, move the status off `Draft`.

If a question genuinely cannot be answered yet — it depends on work that hasn't
landed, or on information nobody has — say so and leave it deferred with the
reason. That is a resolution too; silently leaving it unexamined is not.

## Keeping the trackers in step (required)

The plan's `**Tracking:**` header names its Linear issue and its GitHub
issue. After editing the plan, make the trackers say the same thing the plan
now says. The shape of both issues, the milestone mapping and the fallbacks
when a tool is unavailable are described in `/project:create-plan` under
"Tracking the plan in Linear and GitHub"; read that section rather than
inventing a variant here.

- **Target changed** (the plan moved to another release): move the Linear
  issue to milestone `X.Y` and the GitHub issue to milestone `vX.Y`,
  creating either milestone if it is missing.
- **Status changed:** set the Linear issue's status through the mapping in
  `/project:create-plan`. For `Implemented`, change nothing: merging the pull
  request that carries the plan update moves the Linear issue to QA, and both
  issues stay open until a person has tested the feature. For `Superseded`,
  cancel the Linear issue and close the GitHub one. Never reopen a closed
  issue or move one back; leftover work stays in the plan text.
- **Steps or tracks added:** they stay in the plan. Never open sub-issues.
- **Title changed:** rename both issues to the new H1.
- **Summary, dependencies or migration steps changed:** refresh the issue
  descriptions with the `patch` operations on `save_issue`, and edit the
  GitHub body with `gh issue edit`, so a reader of either tracker sees the
  current design.
- **The header has no trackers** (a plan written before this rule, or one
  marked `Linear —` / `GitHub —`): create the missing tracker now following
  `/project:create-plan`, and fill the header in.

If the Linear MCP tools are not available in this session, update GitHub
only, leave the Linear half of the header as it was, and say in the final
message what still needs doing by hand.

## Recording decisions

When an update settles something significant — a reversal, a cross-plan
constraint, or a decision other plans will need to reference — also add a dated
entry to `docs/plans/decisions.md`, and add a superseding note to any other plan
whose Key Decisions this contradicts. A decision that lives in only one plan
will be missed by whoever reads the other one.
