class AddImportIdToSpreeGiftCards < ActiveRecord::Migration[8.1]
  def change
    add_reference :spree_gift_cards, :import, index: true, if_not_exists: true
  end
end
