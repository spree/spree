class AddAgenticChannelIdToSpreeStores < ActiveRecord::Migration[8.1]
  # The channel agent orders land in (docs/plans/6.2-store-mcp-and-ucp.md).
  # A reference rather than a channel code, so renaming the channel or
  # editing its code keeps it the Agentic channel.
  def change
    add_reference :spree_stores, :agentic_channel, foreign_key: false, index: true
  end
end
