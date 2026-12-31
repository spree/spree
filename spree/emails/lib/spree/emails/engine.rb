require 'rails/engine'

module Spree
  module Emails
    class Engine < Rails::Engine
      isolate_namespace Spree
      engine_name 'spree_emails'

      # Register bundled ActionMailer previews so they show up at /rails/mailers
      # without the host app having to copy any files.
      initializer 'spree_emails.mailer_previews' do |app|
        if app.config.action_mailer.show_previews
          app.config.action_mailer.preview_paths << File.expand_path('previews', __dir__)
        end
      end

      # The customer emails merchants may edit in the dashboard, with the layout
      # and shared partials they are built from. Staff, store-owner and seller
      # emails are deliberately not registered.
      initializer 'spree_emails.editable_templates' do
        {
          'spree/order_mailer/confirm_email' => 'Spree::Emails::Samples::Order',
          'spree/order_mailer/cancel_email' => 'Spree::Emails::Samples::Order',
          'spree/order_mailer/payment_link_email' => 'Spree::Emails::Samples::PaymentLink',
          'spree/order_group_mailer/confirm_email' => 'Spree::Emails::Samples::OrderGroup',
          'spree/fulfillment_mailer/fulfilled_email' => 'Spree::Emails::Samples::Fulfillment',
          'spree/fulfillment_mailer/delivered_email' => 'Spree::Emails::Samples::Fulfillment',
          'spree/return_mailer/refunded_email' => 'Spree::Emails::Samples::Return',
          'spree/invoice_mailer/invoice_email' => 'Spree::Emails::Samples::Invoice',
          'spree/digital_asset_mailer/files_ready_email' => 'Spree::Emails::Samples::Downloads',
          'spree/gift_card_mailer/issued_email' => 'Spree::Emails::Samples::GiftCard',
          'spree/customer_mailer/password_reset_email' => 'Spree::Emails::Samples::PasswordReset',
          'spree/customer_mailer/email_confirmation_email' => 'Spree::Emails::Samples::EmailConfirmation',
          'spree/customer_mailer/data_export_email' => 'Spree::Emails::Samples::DataExport',
          'spree/customer_mailer/data_request_confirmation_email' => 'Spree::Emails::Samples::DataRequestConfirmation',
          'spree/newsletter_mailer/email_confirmation' => 'Spree::Emails::Samples::NewsletterConfirmation',
          'spree/company_mailer/invitation_email' => 'Spree::Emails::Samples::CompanyInvitation',
          'spree/company_mailer/approved_email' => 'Spree::Emails::Samples::CompanyApproved',
          'spree/company_mailer/certificate_verified_email' => 'Spree::Emails::Samples::CompanyCertificate',
          'spree/company_mailer/certificate_revoked_email' => 'Spree::Emails::Samples::CompanyCertificate'
        }.each { |key, sample| Spree.editable_email_templates.register(key, kind: :email, sample: sample) }

        Spree.editable_email_templates.register('layouts/spree/base_mailer', kind: :layout)
        %w[line_item order_summary purchase_totals fulfillment_group summary_row custom_fields].each do |partial|
          Spree.editable_email_templates.register("spree/shared/#{partial}", kind: :partial)
        end
      end

      # Add email event subscribers
      config.after_initialize do
        Spree.subscribers.push(
          Spree::OrderEmailSubscriber,
          Spree::OrderGroupEmailSubscriber,
          Spree::FulfillmentEmailSubscriber,
          Spree::ReturnEmailSubscriber,
          Spree::InvoiceEmailSubscriber,
          Spree::NewsletterSubscriberEmailSubscriber,
          Spree::CustomerEmailSubscriber,
          Spree::CustomerEmailConfirmationSubscriber,
          Spree::DataRequestEmailSubscriber,
          Spree::DataRequestConfirmationEmailSubscriber,
          Spree::CompanyEmailSubscriber,
          Spree::TaxExemptionCertificateEmailSubscriber,
          Spree::DigitalAssetEmailSubscriber,
          Spree::GiftCardEmailSubscriber,
          Spree::SellerEmailSubscriber
        )
      end
    end
  end
end
