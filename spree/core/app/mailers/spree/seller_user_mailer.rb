module Spree
  # Auth emails for seller panel users. Reached via the Seller API's
  # `seller_user.password_reset_requested` event, delivered by
  # Spree::SellerUserEmailSubscriber.
  #
  # Separate from AdminUserMailer even though both address the same user class:
  # what differs is which panel the link opens, and sending a seller to the
  # staff dashboard would land them on a form they cannot submit.
  class SellerUserMailer < BaseMailer
    # The reset token is a mail argument; keep it out of the job log.
    self.delivery_job = Spree::CredentialMailDeliveryJob

    def password_reset_email(seller_user, token, store, redirect_url: nil)
      @user = seller_user
      @current_store = store
      @reset_url = password_reset_url(token, store, redirect_url)

      with_store_locale(store, staff_locale(seller_user, store)) do
        mail_template(
          { user: email_data(seller_user, Spree::Emails::UserSerializer), reset_url: @reset_url },
          to: seller_user.email, store_url: store.formatted_url
        )
      end
    end

    private

    # The panel passes a validated redirect URL when it has one. Without it the
    # panel origin is resolved server-side rather than falling back to the store
    # URL: a storefront link cannot reset a seller password, and the marketplace
    # may never have added the panel to its allowed origins.
    def password_reset_url(token, store, redirect_url)
      target = redirect_url.presence || "#{Spree::Sellers::PanelUrl.call(store: store)}/reset-password"

      append_token(target, token)
    end
  end
end
