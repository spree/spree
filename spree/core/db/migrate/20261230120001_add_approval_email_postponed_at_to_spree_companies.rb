class AddApprovalEmailPostponedAtToSpreeCompanies < ActiveRecord::Migration[8.1]
  def change
    # Set when staff approved the company before its registrant had confirmed
    # their email. The approval email goes out once they do.
    add_column :spree_companies, :approval_email_postponed_at, :datetime
  end
end
