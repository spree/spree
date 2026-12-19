require 'spec_helper'

RSpec.describe Spree::Carts::CompletionFailure do
  def failure_for(error)
    described_class.new(Spree::ServiceModule::Result.new(false, nil, error))
  end

  def coded(code, errors: nil)
    Spree::ServiceModule::ResultError.new({ code: code, message: 'cannot complete', errors: errors }.compact)
  end

  it 'reads a bare message as transient' do
    failure = failure_for('Stripe timeout')

    expect(failure.code).to be_nil
    expect(failure).not_to be_deterministic
    expect(failure.details).to eq({})
  end

  %w[validation_failed coupon_code_unavailable tax_calculation_refused].each do |code|
    it "treats #{code} as blocking" do
      expect(failure_for(coded(code))).to be_blocked
    end
  end

  %w[completion_in_progress payment_failed tax_provider_unavailable].each do |code|
    it "treats #{code} as one a retry can clear" do
      expect(failure_for(coded(code))).not_to be_deterministic
    end
  end

  it 'waits out a cart that is only out of stock' do
    failure = failure_for(coded('validation_failed', errors: [{ code: 'out_of_stock' }]))

    expect(failure).to be_awaiting_stock
    expect(failure).to be_deterministic
    expect(failure).not_to be_blocked
  end

  it 'blocks a cart that is out of stock and fails another requirement too' do
    failure = failure_for(coded('validation_failed', errors: [{ code: 'out_of_stock' }, { code: 'email_required' }]))

    expect(failure).not_to be_awaiting_stock
    expect(failure).to be_blocked
    expect(failure.requirement_codes).to eq(%w[out_of_stock email_required])
  end
end
