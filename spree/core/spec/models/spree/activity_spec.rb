require 'spec_helper'

RSpec.describe Spree::Activity, type: :model do
  let(:order) { create(:completed_order_with_totals) }

  describe '#details_for' do
    let(:payment_entry) do
      build(:activity, subject: order, kind: 'payment.completed', category: 'payments', body: nil,
                       details: { 'amount' => '10.00', 'last4' => '4242', 'transaction_id' => 'ch_1' })
    end
    let(:refund_entry) do
      build(:activity, subject: order, kind: 'payment.refunded', category: 'payments', body: nil,
                       details: { 'amount' => '10.00', 'last4' => '4242', 'refund_id' => 'ref_1', 'transaction_id' => 're_1' })
    end

    it 'shows only the amount to a caller who may read neither payments nor refunds' do
      expect(payment_entry.details_for(payment_records: false, refund_records: false)).to eq('amount' => '10.00')
      expect(refund_entry.details_for(payment_records: false, refund_records: false)).to eq('amount' => '10.00')
    end

    it 'shows a transaction reference to a caller who may read the record it belongs to' do
      expect(payment_entry.details_for(payment_records: true, refund_records: false)).to eq(payment_entry.details)
      expect(refund_entry.details_for(payment_records: true, refund_records: false)).to eq('amount' => '10.00', 'last4' => '4242')
      expect(refund_entry.details_for(payment_records: false, refund_records: true)).
        to eq('amount' => '10.00', 'refund_id' => 'ref_1', 'transaction_id' => 're_1')
    end
  end

  describe 'editing' do
    it 'lets a comment be rewritten within the window and marks it edited' do
      comment = create(:activity, subject: order)

      travel 4.minutes do
        expect(comment.update(body: 'Hold until Tuesday')).to be(true)
        expect(comment.edited_at).to be_present
      end
    end

    it 'refuses a comment once the window has passed' do
      comment = create(:activity, subject: order)

      travel 6.minutes do
        expect(comment.update(body: 'Too late')).to be(false)
        expect(comment.errors[:base]).to include(I18n.t('spree.activity_edit_window_passed', minutes: 5))
      end
    end

    it 'refuses any entry that is not a comment' do
      entry = create(:activity, subject: order, kind: 'order.placed', category: 'order', body: nil)

      expect(entry.update(body: 'Rewritten')).to be(false)
      expect(entry.errors[:base]).to include(I18n.t('spree.activity_not_editable'))
    end

    it 'gives only a comment an edit deadline' do
      comment = create(:activity, subject: order)
      entry = create(:activity, subject: order, kind: 'order.placed', category: 'order', body: nil)

      expect(comment.editable_until).to eq(comment.created_at + 5.minutes)
      expect(entry.editable_until).to be_nil
    end
  end
end
