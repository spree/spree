# How we would like reports written

## Layout and length

One root cause per report, in plain text or simple Markdown, about one page before the reproduction. Use these sections, in this order:

1. **Summary.** Two or three sentences: who the attacker is, what they can do, and to whom.
2. **Severity.** The rating from our threat model, and the line of it that applies.
3. **Affected code.** The gem or package, the files and line numbers, and the API endpoint or public method that reaches them.
4. **Attacker.** The least-privileged credential that works: none, a browser publishable key, a server-side publishable key, a guest cart token, a customer, a seller, limited staff, a scoped secret key, an OAuth token.
5. **Reproduction.** See below.
6. **Impact.** What is read, changed, gained or broken, and for how many customers, sellers or stores.
7. **Suggested fix.** What to change and where. Attach the patch if there is one.
8. **Not verified.** Anything you assumed and did not run, and any setting the finding depends on.

## What every report should state

- The commit of `main` that was studied.
- Whether the finding holds in a default spree-starter installation in production mode. Name any non-default setting, optional gem or decorator it needs.
- Whether it needs a marketplace, B2B companies, more than one store, or a particular payment provider.
- Whether it repeats a pattern from "What has gone wrong before" in the threat model, and which sibling endpoints and parameter shapes you checked.
- Whether you ran the reproduction and saw it succeed. We do not act on a finding that was only read from the code, so say plainly when that is all it is.

## Reproduction

Prefer a failing RSpec example that we can paste into an existing spec file under `spree/api/spec` or `spree/core/spec`, with the command that runs it and the output you saw. The example should fail on `main` and pass with your patch.

When the flaw only shows over HTTP, give the `curl` commands against the seeded server in `/src/server`, in order, with the responses you received. Shorten long responses, and keep the lines that prove the point. If the image has no `/src/server`, write the reproduction as a request spec and say that the server was missing.

## Style

- Start the title with the component, then say what the attacker can do: "Store API: a guest can read another customer's order by number".
- Plain, precise English. Short sentences. No filler and no general security advice.
- Use prefixed ids (`or_…`, `prod_…`) as the API shows them, never database ids.
- Do not include real personal data, working credentials for anything outside the scan, or text copied from other reports.
- Report the same flaw in several endpoints as one report that lists them.
