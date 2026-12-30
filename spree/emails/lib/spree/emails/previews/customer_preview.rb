require 'spree/core/previews/preview_data'

# Preview Spree customer account emails at /rails/mailers/spree/customer
class Spree::CustomerPreview < ActionMailer::Preview
  include Spree::PreviewData::LocaleParam

  def password_reset_email
    Spree::CustomerMailer.password_reset_email(
      Spree::PreviewData.customer,
      'preview-token',
      Spree::PreviewData.store(locale)
    )
  end

  def email_confirmation_email
    customer = Spree::PreviewData.customer
    Spree::CustomerMailer.email_confirmation_email(customer, customer.generate_token_for(:email_confirmation), Spree::PreviewData.store(locale))
  end

  def data_request_confirmation_email
    data_request = Spree::DataRequest.new(
      store: Spree::PreviewData.store(locale), kind: Spree::DataRequest::ERASURE,
      email: Spree::PreviewData.customer.email, requested_at: Time.current
    )

    Spree::CustomerMailer.data_request_confirmation_email(data_request, 'preview-token')
  end

  def data_export_email
    Spree::CustomerMailer.data_export_email(Spree::DataRequest.access.with_status(:completed).last)
  end
end
