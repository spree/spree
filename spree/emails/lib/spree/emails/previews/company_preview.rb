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
    Spree::CompanyMailer.approved_email(Spree::Company.active.where.not(registered_by_id: nil).last)
  end
end
