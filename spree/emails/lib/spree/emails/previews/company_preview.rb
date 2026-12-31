require 'spree/core/previews/preview_data'

# Preview Spree company emails at /rails/mailers/spree/company
class Spree::CompanyPreview < ActionMailer::Preview
  include Spree::PreviewData::LocaleParam

  def invitation_email
    Spree::CompanyMailer.invitation_email(Spree::CompanyInvitation.pending.last)
  end

  def store_owner_notification_email
    Spree::CompanyMailer.store_owner_notification_email(in_preview_locale(Spree::Company.pending.last))
  end

  def approved_email
    # The mailer sends nothing for a company whose founder left or that can't trade.
    registered = Spree::Company.joins(:memberships).
                 where("#{Spree::CompanyMembership.table_name}.customer_id = #{Spree::Company.table_name}.registered_by_id")

    company = registered.reorder(id: :desc).find { |candidate| Spree.company_activation_policy.active?(candidate) }

    Spree::CompanyMailer.approved_email(in_preview_locale(company))
  end

  def certificate_submitted_email
    Spree::CompanyMailer.certificate_submitted_email(certificate_in_preview_locale(Spree::TaxExemptionCertificate.awaiting_review.last))
  end

  def certificate_verified_email
    sent = Spree::TaxExemptionCertificate.where.not(submitted_by: nil)
    Spree::CompanyMailer.certificate_verified_email(certificate_in_preview_locale(sent.verified.last))
  end

  def certificate_revoked_email
    sent = Spree::TaxExemptionCertificate.where.not(submitted_by: nil)
    Spree::CompanyMailer.certificate_revoked_email(certificate_in_preview_locale(sent.revoked.last))
  end

  private

  def certificate_in_preview_locale(certificate)
    in_preview_locale(certificate&.company)
    certificate
  end

  # Overridden in memory when the preview toolbar requests a locale (the change
  # is never saved). Email to staff follows the store's admin language.
  def in_preview_locale(company)
    return company if company.nil? || locale.blank?

    company.store = Spree::PreviewData.store(locale)
    company.store.preferred_admin_locale = locale
    company
  end
end
