# Brands are part of core from Spree 6.1 (docs/plans/6.1-brands.md). Apps
# that followed the Spree tutorial already have their own spree_brands table
# and spree_products.brand_id column, so this adopts what is there instead of
# creating it again, and never drops an app's column or data. It is named so
# it cannot collide with the app's own CreateSpreeBrands migration, which
# would make spree:install:migrations skip it.
class CreateSpreeBrandsAndProductBrandId < ActiveRecord::Migration[8.1]
  CORE_COLUMNS = %w[id store_id name slug metadata created_at updated_at].freeze

  def up
    if table_exists?(:spree_brands)
      adopt_brands_table
    else
      create_table :spree_brands do |t|
        t.references :store, null: false, index: true
        t.string :name, null: false
        # Required by the model. Nullable here so a Spree 5 tutorial table,
        # whose slug was optional, can be adopted as it is.
        t.string :slug
        if t.respond_to?(:jsonb)
          t.jsonb :metadata
        else
          t.json :metadata
        end

        t.timestamps
      end
    end
    add_unique_slug_index

    if column_exists?(:spree_products, :brand_id)
      change_column_null :spree_products, :brand_id, true unless column_for(:spree_products, :brand_id).null
    else
      add_reference :spree_products, :brand, index: false
    end
    add_index :spree_products, :brand_id unless index_exists?(:spree_products, :brand_id)
  end

  # A table with a column core never creates (the tutorial's `active`) was
  # the application's before this migration adopted it, so rolling back
  # refuses rather than drop the application's own data.
  def down
    app_columns = connection.columns(:spree_brands).map(&:name) - CORE_COLUMNS
    if app_columns.any?
      raise ActiveRecord::IrreversibleMigration,
            "spree_brands has columns Spree does not create (#{app_columns.join(', ')}), so it was your " \
            "application's table before Spree adopted it. Rolling back would delete your brands. Drop " \
            'spree_brands and spree_products.brand_id yourself if that is what you want.'
    end

    remove_reference :spree_products, :brand, index: true
    drop_table :spree_brands
  end

  private

  def adopt_brands_table
    adopt_store_reference
    ensure_unique_slugs
    add_column :spree_brands, :name, :string unless column_exists?(:spree_brands, :name)
    add_column :spree_brands, :slug, :string unless column_exists?(:spree_brands, :slug)
    add_column :spree_brands, :metadata, json_type unless column_exists?(:spree_brands, :metadata)
    %i[created_at updated_at].each do |column|
      add_column :spree_brands, column, :datetime unless column_exists?(:spree_brands, column)
    end

    # A required column core does not know (the tutorial's `active`) would make
    # every brand core creates fail to save. It stays, with its values.
    connection.columns(:spree_brands).each do |column|
      next if CORE_COLUMNS.include?(column.name) || column.null || !column.default.nil?

      change_column_null :spree_brands, column.name, true
    end
  end

  # An index the application made without `unique` is replaced, since the
  # model's slug validation relies on the database to settle concurrent saves.
  def add_unique_slug_index
    return if index_exists?(:spree_brands, [:store_id, :slug], unique: true)

    remove_index :spree_brands, [:store_id, :slug] if index_exists?(:spree_brands, [:store_id, :slug])
    add_index :spree_brands, [:store_id, :slug], unique: true
  end

  # Two brands of one store sharing a slug would make the unique index fail
  # with a bare database error, so the run stops first, naming them. Running
  # the migration again after fixing them is safe: every step before this
  # one skips what is already done.
  def ensure_unique_slugs
    return unless column_exists?(:spree_brands, :slug)

    duplicates = select_values('SELECT slug FROM spree_brands WHERE slug IS NOT NULL GROUP BY store_id, slug HAVING COUNT(*) > 1')
    return if duplicates.empty?

    raise <<~MESSAGE
      Several rows of spree_brands in one store share a slug (#{duplicates.uniq.first(10).join(', ')}), so the
      migration cannot add the unique index on store_id and slug. Give each of those brands its own slug, then
      run the migrations again.
    MESSAGE
  end

  # The Spree 5 tutorial built brands without a store. Rows without one go to
  # the installation's store; with several stores only the developer knows
  # which, so the run stops, before changing anything, since not every
  # database rolls back schema changes.
  #
  # The one UPDATE is the backfill `store_id` needs before it can be made
  # required, so it stays here rather than in a rake task: a task could only
  # run after this migration, leaving the column nullable, or before it,
  # when the column does not exist yet. It only runs on a table the
  # application built without a store.
  def adopt_store_reference
    has_column = column_exists?(:spree_brands, :store_id)
    unassigned = select_value("SELECT COUNT(*) FROM spree_brands#{' WHERE store_id IS NULL' if has_column}").to_i
    store_ids = select_values('SELECT id FROM spree_stores WHERE deleted_at IS NULL')
    raise ambiguous_store_message(unassigned, store_ids.size) if unassigned.positive? && store_ids.size != 1

    add_reference :spree_brands, :store, index: true unless has_column
    execute("UPDATE spree_brands SET store_id = #{connection.quote(store_ids.first)} WHERE store_id IS NULL") if unassigned.positive?
    change_column_null :spree_brands, :store_id, false if column_for(:spree_brands, :store_id).null
  end

  def ambiguous_store_message(brands, stores)
    <<~MESSAGE
      #{brands} rows of spree_brands have no store_id, and this installation has #{stores} stores, so the
      migration cannot tell which store each brand belongs to. Give every row a store_id, adding the column
      if it is missing, then run the migrations again. See "Brands are part of core" in the Spree 6.1 upgrade guide.
    MESSAGE
  end

  def json_type
    connection.adapter_name.match?(/postg/i) ? :jsonb : :json
  end

  def column_for(table, name)
    connection.columns(table).find { |column| column.name == name.to_s }
  end
end
