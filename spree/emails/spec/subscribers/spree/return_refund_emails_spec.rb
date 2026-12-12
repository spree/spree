# frozen_string_literal: true

require 'spec_helper'

# V-3909: a provider that confirms refunds by webhook (Adyen, or the test
# gateway in requested mode) left the customer told their money came back
# while the refund was only requested, and nothing corrected it if it failed.
# These drive the real refund and webhook workflows end to end.
RSpec.describe 'return refunded email', events: true do
  let(:store) { @default_store }
  let(:return_record) { create(:received_return, store: store) }
  let(:payment) { return_record.order.payments.completed.first }

  def refund_return
    Spree::Returns::Refund.call(return_record: return_record)
  end

  def provider_reports(action, refund)
    Spree::Payments::HandleModificationWebhook.call(payment_method: refund.payment.payment_method, action: action, record: refund)
  end

  def refund_emails
    ActionMailer::Base.deliveries.select { |mail| mail.subject.include?(return_record.order.number) && mail.to == [return_record.order.email] }
  end

  context 'when the provider confirms the refund later' do
    before { payment.payment_method.update!(preferred_requested_mode: true) }

    it 'sends nothing while the refund is requested' do
      perform_enqueued_jobs { expect(refund_return).to be_success }

      expect(return_record.refunds.sole).to be_requested
      expect(refund_emails).to be_empty
    end

    it 'sends one email once the provider confirms the refund' do
      perform_enqueued_jobs { refund_return }
      refund = return_record.refunds.sole

      perform_enqueued_jobs { provider_reports(:refund_succeeded, refund) }

      expect(refund.reload).to be_completed
      expect(refund_emails.size).to eq(1)
      expect(email_body(refund_emails.sole)).to include(Spree::Money.new(refund.amount, currency: refund.currency).to_s)
    end

    it 'sends nothing again when the provider repeats the confirmation' do
      perform_enqueued_jobs { refund_return }
      refund = return_record.refunds.sole
      perform_enqueued_jobs { provider_reports(:refund_succeeded, refund) }

      perform_enqueued_jobs { provider_reports(:refund_succeeded, refund.reload) }

      expect(refund_emails.size).to eq(1)
    end

    it 'sends nothing when the provider fails the refund' do
      perform_enqueued_jobs { refund_return }
      refund = return_record.refunds.sole

      perform_enqueued_jobs { provider_reports(:refund_failed, refund) }

      expect(refund.reload).to be_failed
      expect(refund_emails).to be_empty
    end

    it 'sends one email when the confirmation is retried after a failed refresh' do
      perform_enqueued_jobs { refund_return }
      refund = return_record.refunds.sole
      allow_any_instance_of(Spree::Order).to receive(:recalculate_totals!).and_raise(ActiveRecord::StatementInvalid, 'lost connection')
      perform_enqueued_jobs { expect { provider_reports(:refund_succeeded, refund) }.to raise_error(ActiveRecord::StatementInvalid) }
      allow_any_instance_of(Spree::Order).to receive(:recalculate_totals!).and_call_original

      perform_enqueued_jobs { provider_reports(:refund_succeeded, refund.reload) }

      expect(refund_emails.size).to eq(1)
    end

    # A split-tender refund where one payment came back and the other did not.
    it 'announces what did go back once the provider fails the last refund' do
      perform_enqueued_jobs { refund_return }
      refund = return_record.refunds.sole
      create(:refund, originator: return_record, payment: payment, amount: 1)

      perform_enqueued_jobs { provider_reports(:refund_failed, refund) }

      expect(refund_emails.size).to eq(1)
      expect(email_body(refund_emails.sole)).to include(Spree::Money.new(1, currency: refund.currency).to_s)
    end
  end

  it 'sends one email when the gateway refunds at once' do
    perform_enqueued_jobs { expect(refund_return).to be_success }

    expect(return_record.refunds.sole).to be_completed
    expect(refund_emails.size).to eq(1)
  end
end
