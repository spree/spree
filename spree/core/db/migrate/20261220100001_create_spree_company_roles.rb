class CreateSpreeCompanyRoles < ActiveRecord::Migration[8.1]
  # Every company owns its roles and every membership and invitation points at
  # one (docs/plans/6.2-company-member-roles.md). The two built-in roles are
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

    seed_built_in_roles

    [:spree_company_memberships, :spree_company_invitations].each do |table|
      add_reference table, :role
      # Rows whose company is gone: memberships and invitations are destroyed
      # with their company, so these are leftovers of raw deletes.
      execute("DELETE FROM #{table} WHERE company_id NOT IN (SELECT id FROM spree_companies)")
      execute(<<~SQL.squish)
        UPDATE #{table} SET role_id = (
          SELECT spree_company_roles.id FROM spree_company_roles
          WHERE spree_company_roles.company_id = #{table}.company_id AND spree_company_roles.name = 'buyer'
        )
      SQL
      change_column_null table, :role_id, false
    end
  end

  def down
    remove_reference :spree_company_invitations, :role
    remove_reference :spree_company_memberships, :role
    drop_table :spree_company_roles
  end

  private

  def seed_built_in_roles
    now = connection.quote(Time.current)
    %w[admin buyer].each do |name|
      execute(<<~SQL.squish)
        INSERT INTO spree_company_roles (company_id, name, created_at, updated_at)
        SELECT id, #{connection.quote(name)}, #{now}, #{now} FROM spree_companies
      SQL
    end
  end
end
