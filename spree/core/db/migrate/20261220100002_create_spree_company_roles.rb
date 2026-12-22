class CreateSpreeCompanyRoles < ActiveRecord::Migration[8.1]
  # The company keys as of this release, written out so the migration does
  # not change with the catalog.
  SEEDED_ROLES = {
    'admin' => %w[read_company_profile write_company_profile read_company_addresses write_company_addresses
                  read_company_carts write_company_carts read_company_orders
                  read_company_members write_company_members],
    'buyer' => %w[read_company_profile read_company_addresses write_company_carts]
  }.freeze

  # Every company owns its roles and every membership and invitation points at
  # one (docs/plans/6.2-company-member-roles.md). Admin and Buyer roles are
  # seeded on existing companies and every existing row becomes a Buyer here,
  # so `role_id` is required from the first day — a deliberate exception to
  # keeping data changes out of migrations. Staff choose Admins afterwards.
  def up
    create_table :spree_company_roles do |t|
      t.references :company, null: false, index: false
      t.string :name, null: false
      if t.respond_to?(:jsonb)
        t.jsonb :permissions
      else
        t.json :permissions
      end
      t.timestamps
    end
    add_index :spree_company_roles, [:company_id, :name], unique: true

    seed_roles

    [:spree_company_memberships, :spree_company_invitations].each do |table|
      add_reference table, :role
      require_role(table)
    end
  end

  def down
    remove_reference :spree_company_invitations, :role
    remove_reference :spree_company_memberships, :role
    drop_table :spree_company_roles
  end

  private

  # MySQL commits each statement here on its own, so an instance still on the
  # old release can add a row after the backfill, which the constraint then
  # refuses. The backfill is run again for it. PostgreSQL holds the table's
  # lock from adding the column until the migration commits.
  def require_role(table)
    attempts ||= 0
    backfill_roles(table)
    change_column_null table, :role_id, false
  rescue ActiveRecord::StatementInvalid
    raise if connection.supports_ddl_transactions? || (attempts += 1) == 5

    retry
  end

  def backfill_roles(table)
    # Again, for companies an instance still on the old release created
    # since the first pass.
    seed_roles
    # Rows whose company is gone: memberships and invitations are destroyed
    # with their company, so these are leftovers of raw deletes.
    execute("DELETE FROM #{table} WHERE company_id NOT IN (SELECT id FROM spree_companies)")
    execute(<<~SQL.squish)
      UPDATE #{table} SET role_id = (
        SELECT spree_company_roles.id FROM spree_company_roles
        WHERE spree_company_roles.company_id = #{table}.company_id AND spree_company_roles.name = 'buyer'
      )
    SQL
  end

  def seed_roles
    now = connection.quote(Time.current)
    SEEDED_ROLES.each do |name, permissions|
      execute(<<~SQL.squish)
        INSERT INTO spree_company_roles (company_id, name, permissions, created_at, updated_at)
        SELECT id, #{connection.quote(name)}, #{connection.quote(permissions.to_json)}, #{now}, #{now} FROM spree_companies
        WHERE NOT EXISTS (
          SELECT 1 FROM spree_company_roles
          WHERE spree_company_roles.company_id = spree_companies.id AND spree_company_roles.name = #{connection.quote(name)}
        )
      SQL
    end
  end
end
