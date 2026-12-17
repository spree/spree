class AddSellerAdditionsToSpreeOptionTypes < ActiveRecord::Migration[8.1]
  # Who added an option type or value to the marketplace's shared list: a
  # seller, a staff member or an API key. And how many values one import has
  # added, so a wrongly mapped column cannot fill the list
  # (docs/plans/6.2-seller-permissions.md).
  def change
    %i[spree_option_types spree_option_values].each do |table|
      add_reference table, :created_by, polymorphic: true, index: { name: "index_#{table}_on_created_by_actor" }
    end

    add_column :spree_imports, :added_option_values_count, :integer, null: false, default: 0
  end
end
