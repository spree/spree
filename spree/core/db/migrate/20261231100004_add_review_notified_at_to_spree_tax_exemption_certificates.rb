class AddReviewNotifiedAtToSpreeTaxExemptionCertificates < ActiveRecord::Migration[8.1]
  def change
    # When staff were emailed about it, so confirming an address again doesn't
    # email them twice.
    add_column :spree_tax_exemption_certificates, :review_notified_at, :datetime
  end
end
