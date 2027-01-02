class AddSubmissionToSpreeTaxExemptionCertificates < ActiveRecord::Migration[8.1]
  def change
    # The flag outlives the person: erasing a customer clears who sent the
    # certificate, and it is still one the company sent itself.
    add_column :spree_tax_exemption_certificates, :submitted_by_customer, :boolean, default: false, null: false
    add_reference :spree_tax_exemption_certificates, :submitted_by
  end
end
