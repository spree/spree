module Spree
  class CustomerMailer < BaseMailer
    # Reset and confirmation tokens are mail arguments; keep them out of the job log.
    self.delivery_job = Spree::CredentialMailDeliveryJob

    # Password reset requested through the Store API (`customer.password_reset_requested`).
    # The link goes to the validated redirect URL when the storefront supplied one,
    # falling back to the store's storefront URL, with the reset token appended.
    def password_reset_email(user, reset_token, store, redirect_url: nil)
      @user = user
      @current_store = store
      base_url = redirect_url.presence || store.storefront_url
      @reset_url = append_token(base_url, reset_token)

      with_store_locale(store) do
        mail_template(
          { customer: email_data(user, Spree::Emails::CustomerSerializer), reset_url: @reset_url },
          to: user.email, store_url: store.storefront_url
        )
      end
    end

    # Asks a customer who registered a company to confirm their address
    # (`customer.email_confirmation_requested`). The storefront owns the page
    # the link opens. An unsaved customer is a preview's sample.
    def email_confirmation_email(customer, confirmation_token, store, expires_at: Spree::Config.customer_email_confirmation_expires_in.minutes.from_now)
      # The address may have been confirmed or changed while the job waited.
      if customer.persisted?
        addressee = store.customers.find_by_token_for(:email_confirmation, confirmation_token)
        return message.perform_deliveries = false unless addressee == customer && addressee.email == customer.email
      end

      @current_store = store
      @confirmation_url = append_token("#{store.storefront_url.to_s.chomp('/')}/account/confirm-email", confirmation_token)

      with_store_locale(store) do
        mail_template(
          { confirmation_url: @confirmation_url, expires_at: expires_at.iso8601 },
          to: customer.email, store_url: store.storefront_url
        )
      end
    end

    # Asks the person to confirm a data request raised from their account
    # (`data_request.confirmation_requested`). The link goes to the validated
    # redirect URL when the storefront supplied one, falling back to the store's
    # storefront URL, with the confirmation token appended.
    def data_request_confirmation_email(data_request, confirmation_token, redirect_url: nil)
      @data_request = data_request
      @current_store = data_request.store
      @confirmation_url = append_token(redirect_url.presence || @current_store.storefront_url, confirmation_token)
      @expires_at = data_request.requested_at + Spree::DataRequest::CONFIRMATION_WINDOW

      with_store_locale(@current_store) do
        mail_template(
          { kind: data_request.kind, confirmation_url: @confirmation_url, expires_at: @expires_at.iso8601 },
          to: data_request.email, store_url: @current_store.storefront_url
        )
      end
    end

    # The finished subject access export (GDPR Art. 15). The link is signed
    # and expires with the request, so the file is reachable by the person who
    # asked for it and not by anyone who later reads the mailbox.
    def data_export_email(data_request)
      @data_request = data_request
      @current_store = data_request.store
      # A store route rather than a raw storage URL: a signed storage link
      # cannot be built off-request on the Disk service, and mailing one would
      # put a direct object address in an inbox where it outlives the request.
      @download_url = Spree::Api::DataRequestUrls.download_url(data_request, @current_store.formatted_url)
      @expires_at = data_request.expires_at

      with_store_locale(@current_store) do
        mail_template(
          { download_url: @download_url, expires_at: @expires_at&.iso8601 },
          to: data_request.email, store_url: @current_store.storefront_url
        )
      end
    end
  end
end
