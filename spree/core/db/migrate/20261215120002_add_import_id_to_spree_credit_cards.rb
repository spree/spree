class AddImportIdToSpreeCreditCards < ActiveRecord::Migration[8.1]
  # The saved-cards import that created the card, so reverting the import
  # removes only the cards it linked (docs/plans/6.2-csv-import-presets-and-order-import.md).
  def change
    add_reference :spree_credit_cards, :import, index: true
  end
end
