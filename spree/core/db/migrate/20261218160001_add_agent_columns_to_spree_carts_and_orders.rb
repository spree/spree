class AddAgentColumnsToSpreeCartsAndOrders < ActiveRecord::Migration[8.1]
  # The shopping agent behind a cart, set only by the server when the cart is
  # created and copied to the order (docs/plans/6.2-store-mcp-and-ucp.md).
  def change
    %i[spree_carts spree_orders].each do |table|
      add_column table, :agent_user_agent, :string
      add_column table, :agent_profile_url, :string
      add_column table, :agent_verified, :boolean, null: false, default: false
      add_column table, :agent_handed_off_at, :datetime
      add_index table, :agent_user_agent
    end
  end
end
