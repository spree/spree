class AddEmailConfirmation < ActiveRecord::Migration[8.1]
  def change
    # When the customer proved they read mail at their current address. Added to
    # the table the configured customer model uses, which an app may have
    # pointed at its own.
    add_column Spree.customer_class.table_name, :email_confirmed_at, :datetime, if_not_exists: true

    # When the store was emailed that the company waits for review.
    add_column :spree_companies, :review_notified_at, :datetime
  end
end
