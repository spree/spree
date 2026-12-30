---
"@spree/sdk": patch
---

Accepting a company invitation now registers a new customer in full. `companyInvitations.accept()` takes the same fields as `customers.create()` apart from the email, including `custom_fields`, `terms_of_service` and `accepts_email_marketing`, and its result carries `token`, `refresh_token` and `user` when it created the account. A customer who accepts while signed in keeps their session and gets the membership alone.

An invitation link that no longer works says why: `lookup()` and `accept()` throw a `404` `SpreeError` whose `code` is `company_invitation_accepted`, `company_invitation_revoked` or `company_invitation_expired`. An unknown token is still `record_not_found`.
