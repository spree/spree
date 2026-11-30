---
"@spree/cli": patch
---

`spree upgrade` on Spree 6.1 or later adds the scheduled jobs the release needs to the `config/recurring.yml` of a project that runs from its own source, as the last upgrade step. The "Next steps" panel now asks you to review and commit that file instead of comparing it with the upgrade guide by hand. `spree task install:recurring_jobs` runs the step alone.
