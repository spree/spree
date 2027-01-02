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

    def send_postponed_submitted_emails(event)
      customer = Spree.customer_class.find_by_prefix_id(event.payload['id'])
      return unless customer

      Spree::TaxExemptionCertificate.awaiting_review.where(company: customer.registered_companies).
        includes(:company).find_each do |certificate|
          notify_store_owner(certificate) unless covered_by_company_email?(certificate)
        end
    end

    # A company waiting for approval has its own email to staff, which leads
    # them to the certificates it had by then. It is sent once, so it says
    # nothing about a certificate sent later.
    def covered_by_company_email?(certificate)
      company = certificate.company
      return false unless company.pending?

      company.review_notified_at.nil? || company.review_notified_at >= certificate.created_at
    end

    # Held back until the company's registrant has confirmed their address, so
    # sign-ups with somebody else's don't fill the inbox.
    def notify_store_owner(certificate)
      return unless certificate&.pending?
      return if certificate.store.new_order_notifications_email.blank?
      return if certificate.company.awaiting_email_confirmation? || !certificate.company.tax_details_open_to_members?
      # An address can be confirmed again after a change: whoever sets the time
      # sends the one email.
      return if Spree::TaxExemptionCertificate.where(id: certificate.id, review_notified_at: nil).
                update_all(review_notified_at: Time.current).zero?

      begin
        queue(CompanyMailer.certificate_submitted_email(certificate.id))
      rescue StandardError
        # Nothing was queued, so the retry of this job has to find it unsent.
        Spree::TaxExemptionCertificate.where(id: certificate.id).update_all(review_notified_at: nil)
        raise
      end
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

      queue(CompanyMailer.public_send(email, certificate.id))
    end

    # Rails answers false, and raises nothing, when the queue refuses a job.
    # Raising has this one retried.
    def queue(message)
      message.deliver_later || raise(ActiveJob::EnqueueError, 'The email was not queued')
    end

    def find_certificate(event)
      Spree::TaxExemptionCertificate.find_by_prefix_id(event.payload['id'])
    end
  end
end
