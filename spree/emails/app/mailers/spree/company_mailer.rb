module Spree
  # Functional mail about companies: the invitation that brings a
  # not-yet-registered buyer into a company node, the notice to the store that
  # a registered company waits for review, and the news of its approval to
  # whoever registered it. Transactional, not marketing: the no-welcome-email
  # rule on customer creation is untouched.
  class CompanyMailer < BaseMailer
    # The invite carries the plaintext token; the storefront owns the
    # acceptance page, so the link resolves against the store URL like other
    # customer-facing links.
    #
    # @param invitation [Spree::CompanyInvitation, Integer]
    def invitation_email(invitation)
      @invitation = invitation.respond_to?(:id) ? invitation : Spree::CompanyInvitation.find(invitation)
      # Re-checked here, not only where the job was enqueued: a queue can sit
      # for minutes, and an invitation revoked in that window must not still
      # arrive carrying a working token.
      return message.perform_deliveries = false unless @invitation.reload.pending?

      @company = @invitation.company
      store = @current_store = @company.store
      @accept_url = append_token(invitation_base_url(store), @invitation.token)

      with_store_locale(store) do
        mail_template(
          { company: email_data(@company, Spree.api.company_serializer), accept_url: @accept_url },
          to: @invitation.email, store_url: store.storefront_url
        )
      end
    end

    # Tells the store that a company registered on the storefront waits for a
    # decision. The answers are what a shopper typed, so the template prints
    # them as escaped text only.
    #
    # @param company [Spree::Company, Integer]
    def store_owner_notification_email(company)
      load_company(company)
      # Staff may have decided, or cleared the address, while the job waited.
      return message.perform_deliveries = false unless @company.pending? && current_store.new_order_notifications_email.present?

      with_store_locale(current_store, staff_locale(nil, current_store)) do
        mail_template(
          {
            company: email_data(@company, Spree.api.company_serializer, expand: ['custom_fields']),
            customer: email_data(@company.registered_by, Spree::Emails::CustomerSerializer),
            answers: registration_answers,
            review_url: "#{Spree::Stores::DashboardUrl.call(store: current_store)}/#{current_store.prefixed_id}/companies/#{@company.prefixed_id}"
          },
          to: current_store.new_order_notifications_email, store_url: current_store.formatted_url
        )
      end
    end

    # Tells the customer who registered a company that it may order. Also sent
    # when staff bring back a denied, suspended or closed company, so the
    # wording holds for a first approval and for a return.
    #
    # @param company [Spree::Company, Integer]
    def approved_email(company)
      load_company(company)
      # They changed their address while the job waited: the email goes out
      # once they confirm the new one.
      return message.perform_deliveries = false if postponed_until_confirmed?

      # Whoever registered it may have left before staff brought it back. The
      # policy and not the status alone: an approved company under a suspended
      # parent can't order, which is what the email promises.
      return message.perform_deliveries = false unless @company.customers.include?(@company.registered_by) &&
                                                       Spree.company_activation_policy.active?(@company)

      with_store_locale(current_store) do
        mail_template(
          { company: email_data(@company, Spree.api.company_serializer) },
          to: @company.registered_by.email, store_url: current_store.storefront_url
        )
      end
    end

    # Tells the store that a company sent an exemption certificate.
    #
    # @param certificate [Spree::TaxExemptionCertificate, Integer]
    def certificate_submitted_email(certificate)
      # Taken back while the job waited: there is nothing left to review.
      return message.perform_deliveries = false unless load_certificate(certificate)
      return message.perform_deliveries = false unless @certificate.pending? && current_store.new_order_notifications_email.present?

      with_store_locale(current_store, staff_locale(nil, current_store)) do
        mail_template(
          certificate_data.merge(
            review_url: "#{Spree::Stores::DashboardUrl.call(store: current_store)}/#{current_store.prefixed_id}/companies/#{@company.prefixed_id}"
          ),
          to: current_store.new_order_notifications_email, store_url: current_store.formatted_url
        )
      end
    end

    # Tells the member who sent a certificate that it was accepted.
    #
    # @param certificate [Spree::TaxExemptionCertificate, Integer]
    def certificate_verified_email(certificate)
      certificate_decision_email(certificate, :verified?)
    end

    # Tells the member who sent a certificate that it was turned down, or no
    # longer counts.
    #
    # @param certificate [Spree::TaxExemptionCertificate, Integer]
    def certificate_revoked_email(certificate)
      certificate_decision_email(certificate, :revoked?)
    end

    private

    def certificate_decision_email(certificate, decision)
      return message.perform_deliveries = false unless load_certificate(certificate)

      # Whoever left the company, or lost sight of its details, hears no more.
      policy = Spree.storefront_access_policy_class.new(user: @certificate.submitted_by, store: current_store)
      return message.perform_deliveries = false unless @certificate.public_send(decision) &&
                                                       policy.permitted?('read_company_profile', on: @company)

      with_store_locale(current_store) do
        mail_template(certificate_data, to: @certificate.submitted_by.email, store_url: current_store.storefront_url)
      end
    end

    def load_certificate(certificate)
      @certificate = certificate.respond_to?(:id) ? certificate : Spree::TaxExemptionCertificate.find_by(id: certificate)
      load_company(@certificate.company) if @certificate
      @certificate
    end

    def certificate_data
      {
        company: email_data(@company, Spree.api.company_serializer),
        certificate: email_data(@certificate, Spree.api.tax_exemption_certificate_serializer)
      }
    end

    # Decided under the lock that confirming takes: either they have confirmed
    # by now, or their confirmation finds the time set here.
    def postponed_until_confirmed?
      return false unless @company.awaiting_email_confirmation?

      @company.registered_by.with_lock do
        @company.reload.awaiting_email_confirmation? && @company.update_columns(approval_email_postponed_at: Time.current)
      end
    end

    def load_company(company)
      @company = company.respond_to?(:id) ? company : Spree::Company.find(company)
      @current_store = @company.store
    end

    # Staff can edit metadata, so its shape is checked again here.
    def registration_answers
      answers = @company.metadata.to_h['registration']
      return [] unless answers.is_a?(Hash)

      answers.map { |question, answer| { question: question, answer: answer.to_s } }
    end

    def invitation_base_url(store)
      "#{store.storefront_url.to_s.chomp('/')}/account/company-invitation"
    end
  end
end
