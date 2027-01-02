class AddTaxIdentifierSnapshotToSpreePaymentSessions < ActiveRecord::Migration[8.1]
  def change
    # The tax number the sale was taxed with when payment was asked for. Null
    # when nobody recorded one; an empty object when the sale had none.
    change_table :spree_payment_sessions do |t|
      if t.respond_to?(:jsonb)
        t.jsonb :tax_identifier_snapshot
      else
        t.json :tax_identifier_snapshot
      end
    end
  end
end
