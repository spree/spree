require 'spree/core/previews/preview_data'

# Preview Spree company emails at /rails/mailers/spree/company
class Spree::CompanyPreview < ActionMailer::Preview
  include Spree::PreviewData::LocaleParam

  def invitation_email
    Spree::CompanyMailer.invitation_email(Spree::CompanyInvitation.pending.last)
  end

  def store_owner_notification_email
    Spree::CompanyMailer.store_owner_notification_email(Spree::Company.pending.last)
  end

  def approved_email
    # The mailer sends nothing for a company whose founder left or that can't trade.
    registered = Spree::Company.joins(:memberships).
                 where("#{Spree::CompanyMembership.table_name}.customer_id = #{Spree::Company.table_name}.registered_by_id")

    Spree::CompanyMailer.approved_email(registered.reorder(id: :desc).find { |company| Spree.company_activation_policy.active?(company) })
  end
end
