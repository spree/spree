---
"@spree/admin-sdk": minor
---

`BusinessEntity` gains `external_references`, the ids other systems know the company by, and `client.businessEntities.create` and `update` accept it. Under the `avalara` key it holds the company code of the entity's Avalara account, which the Avalara tax provider reports the entity's sales under: `client.businessEntities.update(id, { external_references: { avalara: 'NORTHWINDFR' } })`. A blank value removes a reference. A business entity can also be addressed by a reference in place of its id, as `external:avalara:NORTHWINDFR`. A create that names a reference another business entity holds is refused with `conflicting_external_reference`. `TaxProviderNotice` gains `blocking`, false for a setup issue the tax engine still calculates with.
