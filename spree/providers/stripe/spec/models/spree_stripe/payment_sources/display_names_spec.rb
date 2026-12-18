require 'spec_helper'

RSpec.describe 'SpreeStripe::PaymentSources display names' do
  {
    SpreeStripe::PaymentSources::Blik => 'BLIK',
    SpreeStripe::PaymentSources::Bancontact => 'Bancontact',
    SpreeStripe::PaymentSources::Eps => 'EPS',
    SpreeStripe::PaymentSources::Twint => 'TWINT',
    SpreeStripe::PaymentSources::MbWay => 'MB WAY',
    SpreeStripe::PaymentSources::RevolutPay => 'Revolut Pay',
    SpreeStripe::PaymentSources::Mobilepay => 'MobilePay'
  }.each do |source_class, display_name|
    it "names #{source_class.name.demodulize} as its owner writes it and offers only a refund" do
      source = source_class.new

      expect(source.display_name).to eq(display_name)
      expect(source.actions).to eq(%w[credit])
    end
  end
end
