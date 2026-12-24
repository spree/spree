require 'spec_helper'
require 'rake'

describe 'spree:money:audit_capture_events' do
  use_record_fixtures

  subject { Rake::Task['spree:money:audit_capture_events'] }

  before(:all) do
    Rake::Task.define_task(:environment)
    load Spree::Core::Engine.root.join('lib', 'tasks', 'money.rake')
  end

  before { subject.reenable }

  let(:yen_payment) do
    Spree::Payment.create!(
      order: spree_orders(:placed).tap { |order| order.update_columns(total: 1000, currency: 'JPY') },
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship),
      response_code: 'BGS-1',
      amount: 1000
    )
  end
  let(:dollar_payment) do
    Spree::Payment.create!(
      order: spree_orders(:other_placed),
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship),
      response_code: 'BGS-2',
      amount: 10
    )
  end
  let!(:yen_event) { yen_payment.capture_events.create!(amount: 100_000) }

  let(:forint_payment) do
    Spree::Payment.create!(
      order: spree_orders(:third_placed).tap { |order| order.update_columns(total: 1000, currency: 'HUF') },
      payment_method: spree_payment_methods(:credit_card),
      source: spree_credit_cards(:ready_to_ship),
      response_code: 'BGS-3',
      amount: 1000
    )
  end
  let!(:forint_event) { forint_payment.capture_events.create!(amount: 100_000) }

  before { dollar_payment.capture_events.create!(amount: 10) }

  it 'lists events in currencies without two decimals with both readings, and changes nothing' do
    expect { subject.invoke }.to output(
      /#{yen_event.prefixed_id}\t#{yen_payment.number}\tJPY\trecorded=100000\tif_from_capture=1000\tpayment_amount=1000\n.*2 capture event/m
    ).to_stdout

    expect(yen_event.reload.amount).to eq(100_000)
  end

  # The wrong records were written with the Money gem's exponent, which gives
  # the forint no decimals although ISO 4217 gives it two.
  it 'lists forint events, which ISO 4217 writes with two decimals' do
    expect { subject.invoke }.to output(/#{forint_event.prefixed_id}\t.*HUF\trecorded=100000\.00\tif_from_capture=1000\.00/).to_stdout
  end
end
