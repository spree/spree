---
"@spree/admin-sdk": minor
---

`Payment` gains `failure_kind`: why its last authorization or charge failed, or `null`. It is as precise as the payment provider said, such as `insufficient_funds`, `expired_card` or `incorrect_cvc`, and each reason belongs to one general kind, which a provider gives when it knows no more: `declined`, `action_required`, `incorrect_details`, `source_invalid`, `fraud_suspected` or `processing_error`. Payment lists filter on it with `q[failure_kind_eq]`.
