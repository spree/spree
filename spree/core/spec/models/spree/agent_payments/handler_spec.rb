require 'spec_helper'

RSpec.describe Spree::AgentPayments::Handler do
  it "builds an id from the provider's short name and the payment method's prefixed id" do
    payment_method = create(:check_payment_method)

    expect(described_class.id_for('example', payment_method)).to eq("example_#{payment_method.prefixed_id}")
  end
end
