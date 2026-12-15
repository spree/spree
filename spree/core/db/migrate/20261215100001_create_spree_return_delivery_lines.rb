class CreateSpreeReturnDeliveryLines < ActiveRecord::Migration[8.1]
  # The delivery charge a return gives back, per fulfillment, so a customer who
  # withdraws from a purchase is repaid what they paid for delivery as well as
  # for the goods (Directive 2011/83/EU, Article 13). The tax inside it is a
  # credit row on spree_tax_lines, like the tax a return line gives back.
  def change
    create_table :spree_return_delivery_lines do |t|
      t.references :return, null: false, index: false
      t.references :fulfillment, null: false
      t.decimal :amount, precision: 19, scale: 4, null: false, default: 0
      t.timestamps
    end

    add_index :spree_return_delivery_lines, [:return_id, :fulfillment_id], unique: true

    add_reference :spree_tax_lines, :return_delivery_line, index: true
  end
end
