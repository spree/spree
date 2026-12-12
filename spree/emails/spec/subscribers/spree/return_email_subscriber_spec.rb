require 'spec_helper'

describe Spree::ReturnEmailSubscriber do
  let(:store) { @default_store }
  let(:return_record) { create(:received_return, store: store) }

  def handle(prefixed_id)
    event = instance_double(Spree::Event, payload: { 'id' => prefixed_id })
    described_class.new.handle(event)
  end

  it 'mails the customer when the refund is completed' do
    create(:store_credit, originator: return_record, amount: 10)

    expect {
      handle(return_record.prefixed_id)
    }.to have_enqueued_job(ActionMailer::MailDeliveryJob).with(
      'Spree::ReturnMailer', 'refunded_email', 'deliver_now', args: [return_record.id]
    )
  end

  it 'sends nothing when the refund was reversed before the email went out' do
    create(:refund, :failed, originator: return_record, payment: return_record.order.payments.completed.first, amount: 10)

    expect { handle(return_record.prefixed_id) }.not_to have_enqueued_job(ActionMailer::MailDeliveryJob)
  end

  it 'sends nothing for a return that no longer exists' do
    expect { handle('ret_missing') }.not_to have_enqueued_job(ActionMailer::MailDeliveryJob)
  end
end
