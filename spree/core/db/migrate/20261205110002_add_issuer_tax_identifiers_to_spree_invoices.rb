class AddIssuerTaxIdentifiersToSpreeInvoices < ActiveRecord::Migration[8.1]
  # The issuer tax numbers a generated document printed, so a credit note
  # shows the same ones and an accountant can tell which registration an
  # invoice was issued under (docs/plans/6.1-invoices-and-receipts.md,
  # Decision 20).
  def change
    change_table :spree_invoices do |t|
      if t.respond_to?(:jsonb)
        t.jsonb :issuer_tax_identifiers
      else
        t.json :issuer_tax_identifiers
      end
    end
  end
end
