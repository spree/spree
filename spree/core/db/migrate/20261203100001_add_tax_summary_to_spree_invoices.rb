class AddTaxSummaryToSpreeInvoices < ActiveRecord::Migration[8.1]
  # The net, tax and gross per tax rate of a generated document, so a later
  # credit note corrects the rates the document charged, whatever the order
  # has become since (docs/plans/6.1-invoices-and-receipts.md, Decision 17).
  def change
    change_table :spree_invoices do |t|
      if t.respond_to?(:jsonb)
        t.jsonb :tax_summary
      else
        t.json :tax_summary
      end
    end
  end
end
