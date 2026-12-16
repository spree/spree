class CreateSpreeSellerRoles < ActiveRecord::Migration[8.1]
  def change
    create_table :spree_seller_roles do |t|
      t.references :store, null: false, index: false
      t.string :name, null: false
      t.string :description
      if t.respond_to?(:jsonb)
        t.jsonb :permissions
      else
        t.json :permissions
      end
      t.boolean :all_permissions, null: false, default: false
      t.boolean :owner, null: false, default: false

      t.timestamps null: false
    end
    add_index :spree_seller_roles, [:store_id, :name], unique: true
    add_index :spree_seller_roles, [:store_id, :owner]

    add_reference :spree_roles, :seller_role, null: true, index: true
  end
end
