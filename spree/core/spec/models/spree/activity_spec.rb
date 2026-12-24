require 'spec_helper'

RSpec.describe Spree::Activity, type: :model do
  use_record_fixtures

  let(:order) { spree_orders(:placed) }

  describe '#details_for' do
    let(:payment_entry) do
      Spree::Activity.new(
        subject: order,
        kind: 'payment.completed',
        category: 'payments',
        body: nil,
        details: { 'amount' => '10.00', 'last4' => '4242', 'transaction_id' => 'ch_1' }
      )
    end
    let(:refund_entry) do
      Spree::Activity.new(
        subject: order,
        kind: 'payment.refunded',
        category: 'payments',
        body: nil,
        details: { 'amount' => '10.00', 'last4' => '4242', 'refund_id' => 'ref_1', 'transaction_id' => 're_1' }
      )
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
      comment = Spree::Activity.create!(
        kind: 'comment',
        category: 'comments',
        body: 'Customer asked to hold the parcel until Monday.',
        subject: order
      )

      travel 4.minutes do
        expect(comment.update(body: 'Hold until Tuesday')).to be(true)
        expect(comment.edited_at).to be_present
      end
    end

    it 'refuses a comment once the window has passed' do
      comment = Spree::Activity.create!(
        kind: 'comment',
        category: 'comments',
        body: 'Customer asked to hold the parcel until Monday.',
        subject: order
      )

      travel 6.minutes do
        expect(comment.update(body: 'Too late')).to be(false)
        expect(comment.errors[:base]).to include(I18n.t('spree.activity_edit_window_passed', minutes: 5))
      end
    end

    it 'refuses any entry that is not a comment' do
      entry = Spree::Activity.create!(subject: order, kind: 'order.placed', category: 'order', body: nil)

      expect(entry.update(body: 'Rewritten')).to be(false)
      expect(entry.errors[:base]).to include(I18n.t('spree.activity_not_editable'))
    end

    it 'gives only a comment an edit deadline' do
      comment = Spree::Activity.create!(
        kind: 'comment',
        category: 'comments',
        body: 'Customer asked to hold the parcel until Monday.',
        subject: order
      )
      entry = Spree::Activity.create!(subject: order, kind: 'order.placed', category: 'order', body: nil)

      expect(comment.editable_until).to eq(comment.created_at + 5.minutes)
      expect(entry.editable_until).to be_nil
    end
  end
end
