require 'spec_helper'

RSpec.describe 'SpreeAdyen payment sources paid later' do
  use_record_fixtures

  let(:store) { Spree::Store.default }
  let(:gateway) do
    SpreeAdyen::Gateway.create!(
      name: 'Adyen 1',
      preferences: { api_key: ENV.fetch('ADYEN_API_KEY', 'adyen_api_key_test'),
                     merchant_account: ENV.fetch('ADYEN_MERCHANT_ACCOUNT', 'SpreeTestECOM'),
                     test_mode: true },
      store: store
    )
  end
  let(:order) { spree_orders(:placed) }
  let(:digital_link) do
    Spree::DigitalLink.create!(
      digital_asset: Spree::DigitalAsset.create!(variant: spree_variants(:shirt), attachment: attachable_fixture('thinking-cat.jpg')),
      line_item: order.line_items.first
    )
  end

  before do
    order.payments.delete_all
    order.update_columns(payment_status: 'authorized')
  end

  %w[BankTransfer Boleto].each do |name|
    it "holds back a download until the #{name.underscore.humanize(capitalize: false)} is paid" do
      source = "SpreeAdyen::PaymentSources::#{name}".constantize.create!(payment_method: gateway)
      payment = Spree::Payment.create!(
        response_code: 'BGS-1',
        order: order,
        payment_method: gateway,
        source: source,
        amount: order.total,
        status: 'pending'
      )
      expect(digital_link.reload.authorizable?).to be false

      payment.update_columns(status: 'completed')
      order.update_columns(payment_status: 'paid')
      expect(digital_link.reload.authorizable?).to be true
    end
  end
end
