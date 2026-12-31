# frozen_string_literal: true

module Spree
  # Tells staff about an exemption certificate a company sent, and whoever sent
  # it about the decision.
  class TaxExemptionCertificateEmailSubscriber < Spree::Subscriber
    subscribes_to 'tax_exemption_certificate.submitted', 'tax_exemption_certificate.verified', 'tax_exemption_certificate.revoked',
                  'customer.email_confirmed'

    on 'tax_exemption_certificate.submitted', :send_submitted_email
    on 'tax_exemption_certificate.verified', :send_verified_email
    on 'tax_exemption_certificate.revoked', :send_revoked_email
    on 'customer.email_confirmed', :send_postponed_submitted_emails

    private

    def send_submitted_email(event)
      notify_store_owner(find_certificate(event))
    end

    # A company waiting for approval has its own email to staff at this moment,
    # which leads them to its certificates. One already approved has none.
    def send_postponed_submitted_emails(event)
      customer = Spree.customer_class.find_by_prefix_id(event.payload['id'])
      return unless customer

      Spree::TaxExemptionCertificate.awaiting_review.
        where(company: customer.registered_companies.where.not(status: 'pending')).
        find_each { |certificate| notify_store_owner(certificate) }
    end

    # Held back until the company's registrant has confirmed their address, so
    # sign-ups with somebody else's don't fill the inbox.
    def notify_store_owner(certificate)
      return unless certificate&.pending?
      return if certificate.store.new_order_notifications_email.blank?
      return if certificate.company.awaiting_email_confirmation?

      CompanyMailer.certificate_submitted_email(certificate.id).deliver_later
    end

    def send_verified_email(event)
      send_decision(event, :certificate_verified_email)
    end

    def send_revoked_email(event)
      send_decision(event, :certificate_revoked_email)
    end

    def send_decision(event, email)
      certificate = find_certificate(event)
      return unless certificate&.submitted_by
      return unless certificate.store.sends_customer_email?("spree/company_mailer/#{email}")

      CompanyMailer.public_send(email, certificate.id).deliver_later
    end

    def find_certificate(event)
      Spree::TaxExemptionCertificate.find_by_prefix_id(event.payload['id'])
    end
  end
end
