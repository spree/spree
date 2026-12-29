class AddRegisteredByToSpreeCompanies < ActiveRecord::Migration[8.1]
  def change
    # The customer who registered the company from the storefront. Empty on a
    # company staff created, and on every company that exists already.
    add_reference :spree_companies, :registered_by, null: true, index: true
  end
end
