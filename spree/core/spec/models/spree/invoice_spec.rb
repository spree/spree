require 'spec_helper'

RSpec.describe Spree::Invoice, type: :model do
  let(:store) { @default_store }
  let!(:entity) { create(:business_entity, store: store) }
  let(:order) { create(:completed_order_with_totals, store: store) }

  describe '.issuer_for' do
    it "is the store's business entity for a first-party order" do
      expect(described_class.issuer_for(order)).to eq(store.default_business_entity)
    end

    it "is the seller for a seller's order" do
      seller = create(:seller, store: store)
      order.update_columns(seller_id: seller.id)

      expect(described_class.issuer_for(order.reload)).to eq(seller)
    end

    it "is the store's business entity for a platform-remitted seller" do
      seller = create(:seller, store: store, tax_remittance: 'platform')
      order.update_columns(seller_id: seller.id)

      expect(described_class.issuer_for(order.reload)).to eq(store.default_business_entity)
    end
  end

  describe 'validations' do
    it 'is valid from the factory' do
      expect(build(:invoice, order: order)).to be_valid
    end

    it 'requires a file' do
      invoice = build(:invoice, order: order)
      invoice.file.detach

      expect(invoice).not_to be_valid
      expect(invoice.errors[:file]).to be_present
    end

    it 'refuses a file that is not a PDF, whatever it is called' do
      invoice = build(:invoice, order: order)
      invoice.file.attach(io: StringIO.new('<html><script>alert(1)</script></html>'), filename: 'invoice.pdf', content_type: 'application/pdf')

      expect(invoice).not_to be_valid
      expect(invoice.errors.details[:file]).to include(error: :spree_content_type_not_allowed)
    end

    it 'belongs to exactly one of an order and a seller payout' do
      invoice = build(:invoice, order: order, seller_payout: create(:seller_payout, store: store))

      expect(invoice).not_to be_valid
      expect(invoice.errors.details[:base]).to include(error: :invoice_parent_required)
    end

    it "refuses an issuer other than the order's" do
      seller = create(:seller, store: store)
      invoice = build(:invoice, order: order, issuer: seller)

      expect(invoice).not_to be_valid
      expect(invoice.errors.details[:issuer]).to include(error: :invoice_issuer_mismatch)
    end

    it 'keeps numbers unique per issuer and kind' do
      create(:invoice, order: order, number: 'FV/1')

      expect(build(:invoice, order: order, number: 'FV/1')).not_to be_valid
      expect(build(:invoice, :credit_note, order: order, number: 'FV/1')).to be_valid
    end

    it 'needs a credit note to carry a total of zero or less, and anything else zero or more' do
      expect(build(:invoice, order: order, total: -5)).not_to be_valid
      expect(build(:invoice, :credit_note, order: order, total: 5)).not_to be_valid
    end

    it 'needs a credit note to carry net and tax totals of zero or less too' do
      credit_note = build(:invoice, :credit_note, order: order, net_total: 16.26, tax_total: 3.74)

      expect(credit_note).not_to be_valid
      expect(credit_note.errors.details).to include(net_total: [hash_including(error: :less_than_or_equal_to)],
                                                    tax_total: [hash_including(error: :less_than_or_equal_to)])
    end

    it 'needs an invoice or receipt to carry net and tax totals of zero or more' do
      invoice = build(:invoice, order: order, total: 10, net_total: -1, tax_total: -1)

      expect(invoice).not_to be_valid
      expect(invoice.errors.details).to include(net_total: [hash_including(error: :greater_than_or_equal_to)],
                                                tax_total: [hash_including(error: :greater_than_or_equal_to)])
    end

    it 'lets only a credit note or an invoice replacing a receipt point at an original' do
      original = create(:invoice, order: order)
      receipt = create(:invoice, :receipt, order: order)
      credit_note = create(:invoice, :credit_note, order: order, original_invoice: original)

      expect(build(:invoice, order: order, original_invoice: receipt)).to be_valid
      expect(build(:invoice, order: order, original_invoice: original)).not_to be_valid
      expect(build(:invoice, :credit_note, order: order, original_invoice: credit_note)).not_to be_valid
      expect(build(:invoice, :credit_note, order: order, original_invoice_id: 0)).not_to be_valid
    end

    it 'refuses an original invoice from another order' do
      other = create(:invoice)
      credit_note = build(:invoice, :credit_note, order: order, original_invoice: other)

      expect(credit_note).not_to be_valid
      expect(credit_note.errors[:original_invoice]).to be_present
    end
  end

  describe '.creditable_total' do
    let!(:receipt) { create(:invoice, :receipt, order: order, total: 100, net_total: '81.30'.to_d, tax_total: '18.70'.to_d) }

    it 'is what the credit notes of the original have not yet given back' do
      create(:invoice, :credit_note, order: order, original_invoice: receipt, total: -30)

      expect(described_class.creditable_total(order, original: receipt)).to eq(70)
    end

    it 'is nothing for a receipt an invoice replaced, which is corrected through that invoice' do
      invoice = create(:invoice, order: order, original_invoice: receipt, total: 100)

      expect(described_class.creditable_total(order, original: receipt)).to eq(0)
      expect(described_class.creditable_total(order, original: invoice)).to eq(100)
      expect(described_class.creditable_total(order)).to eq(100)
    end

    it "counts the order's credit notes that correct no document" do
      create(:invoice, :credit_note, order: order, original_invoice: nil, total: -40)

      expect(described_class.creditable_total(order)).to eq(60)
      expect(described_class.creditable_total(order, original: receipt)).to eq(100)
    end
  end

  describe 'credit note limit' do
    let!(:receipt) { create(:invoice, :receipt, order: order, total: 100, net_total: '81.30'.to_d, tax_total: '18.70'.to_d) }

    it 'refuses a credit note giving back more than is left of its original' do
      credit_note = build(:invoice, :credit_note, order: order, original_invoice: receipt, total: -500, net_total: nil, tax_total: nil)

      expect(credit_note).not_to be_valid
      expect(credit_note.errors.details[:total]).to include(hash_including(error: :invoice_credit_exceeds_remaining))
      expect(build(:invoice, :credit_note, order: order, original_invoice: receipt, total: -100, net_total: nil, tax_total: nil)).to be_valid
    end

    it 'counts the credit notes already saved against the original' do
      create(:invoice, :credit_note, order: order, original_invoice: receipt, total: -100, net_total: nil, tax_total: nil)

      expect(build(:invoice, :credit_note, order: order, original_invoice: receipt, total: -1, net_total: nil, tax_total: nil)).not_to be_valid
      expect(build(:invoice, :credit_note, order: order, original_invoice: receipt, total: 0, net_total: 0, tax_total: 0)).to be_valid
    end

    it 'refuses a credit note with no original giving back more than the order is charged' do
      credit_note = build(:invoice, :credit_note, order: order, original_invoice: nil, total: '-100.01'.to_d,
                                                  net_total: nil, tax_total: nil)
      expect(credit_note).not_to be_valid
    end
  end

  describe '.standing_for' do
    it 'keeps a free receipt superseded by a later upload, even one dated earlier' do
      order.update_columns(total: 0)
      create(:invoice, :receipt, order: order, total: 0, issued_on: Date.new(2026, 12, 4))
      paid = create(:invoice, :receipt, order: order, total: 10, issued_on: Date.new(2026, 12, 3))
      create(:invoice, :credit_note, order: order, original_invoice: paid, total: -10)

      expect(described_class.standing_for(order)).to be_empty
    end

    it 'counts a free receipt as standing while the order charges nothing' do
      order.update_columns(total: 0)
      free = create(:invoice, :receipt, order: order, total: 0)

      expect(described_class.standing_for(order)).to eq([free])
    end
  end

  describe 'immutability' do
    let!(:invoice) { create(:invoice, order: order) }

    it 'refuses changes to what the invoice says' do
      expect(invoice.update(number: 'CHANGED', total: 1)).to be(false)
      expect(invoice.errors.details[:number]).to include(error: :invoice_immutable)
    end

    it 'accepts metadata' do
      expect(invoice.update(metadata: { 'erp' => '42' })).to be(true)
    end

    it 'records when it was first sent, and keeps that date when sent again' do
      invoice.mark_sent!
      first_sent_at = invoice.reload.sent_at

      travel(1.day) { invoice.mark_sent! }

      expect(invoice.reload.sent_at).to eq(first_sent_at)
    end

    it 'stays unsent when its invoice.sent payload cannot be built' do
      allow(invoice).to receive(:event_payload_for).and_raise(StandardError)

      expect { invoice.mark_sent! }.to raise_error(StandardError)
      expect(invoice.sent_at).to be_nil
      expect(invoice.reload.sent_at).to be_nil
    end

    it 'publishes invoice.sent once when another delivery marked it sent first' do
      stale_copy = described_class.find(invoice.id)
      invoice.mark_sent!

      expect(stale_copy).not_to receive(:publish_event)
      stale_copy.mark_sent!
    end

    it 'still names a seller who has since left the marketplace' do
      seller = create(:seller, store: store, legal_name: 'Acme GmbH')
      order.update_columns(seller_id: seller.id)
      seller_invoice = create(:invoice, order: order.reload)
      seller.destroy

      expect(seller_invoice.reload.issuer_name).to eq('Acme GmbH')
      expect(seller_invoice.update(metadata: { 'k' => 'v' })).to be(true)
    end
  end

  describe 'deletion' do
    it 'allows deleting an unsent upload' do
      invoice = create(:invoice, order: order)

      expect(invoice.destroy).to be_truthy
    end

    it "reopens the buyer's request the deleted upload had fulfilled" do
      invoice = create(:invoice, order: order)
      request = create(:invoice_request, order: order, status: 'fulfilled', invoice: invoice)

      invoice.destroy

      expect(request.reload).to have_attributes(status: 'open', invoice_id: nil)
    end

    it 'hands the request to another invoice on the order rather than reopening it' do
      first = create(:invoice, order: order)
      second = create(:invoice, order: order)
      request = create(:invoice_request, order: order, status: 'fulfilled', invoice: first)

      first.destroy

      expect(request.reload).to have_attributes(status: 'fulfilled', invoice: second)
    end

    it 'refuses deleting a sent invoice' do
      invoice = create(:invoice, :sent, order: order)

      expect(invoice.destroy).to be(false)
      expect(invoice.errors.details[:base]).to include(error: :invoice_cannot_be_deleted)
    end

    it 'refuses deleting an invoice sent since it was loaded' do
      invoice = create(:invoice, order: order)
      loaded_before_sending = described_class.find(invoice.id)
      invoice.mark_sent!

      expect(loaded_before_sending.destroy).to be(false)
      expect(described_class.exists?(invoice.id)).to be(true)
    end

    it 'refuses deleting a generated invoice' do
      invoice = create(:invoice, order: order, source: 'generated')

      expect(invoice.destroy).to be(false)
      expect(invoice.errors.details[:base]).to include(error: :invoice_cannot_be_deleted)
      expect(described_class.exists?(invoice.id)).to be(true)
    end

    it 'keeps an order holding an invoice from being destroyed' do
      create(:invoice, order: order)

      expect(order.destroy).to be(false)
    end
  end

  describe '#recipient_email' do
    it "is the order's email" do
      expect(build(:invoice, order: order).recipient_email).to eq(order.email)
    end

    it "is the seller's billing email for a commission invoice" do
      seller = create(:seller, store: store, billing_email: 'billing@seller.test')
      payout = create(:seller_payout, seller: seller, store: store)

      expect(build(:invoice, :commission, seller_payout: payout).recipient_email).to eq('billing@seller.test')
    end

    it 'still reaches a seller who has since left the marketplace' do
      seller = create(:seller, store: store, billing_email: 'billing@seller.test')
      invoice = create(:invoice, :commission, seller_payout: create(:seller_payout, seller: seller, store: store))
      seller.destroy

      expect(described_class.find(invoice.id).recipient_email).to eq('billing@seller.test')
    end
  end

  describe '#can_be_resent?' do
    it 'is false for a commission invoice whose seller has no email to send it to' do
      seller = create(:seller, store: store)
      seller.update_columns(billing_email: nil, contact_email: nil)
      invoice = build(:invoice, :commission, seller_payout: create(:seller_payout, seller: seller, store: store))

      expect(invoice.can_be_resent?).to be(false)
    end

    it "is false when the store has turned off its buyers' emails" do
      invoice = build(:invoice, order: order)
      expect(invoice.can_be_resent?).to be(true)

      allow(invoice.store).to receive(:prefers_send_consumer_transactional_emails?).and_return(false)
      expect(invoice.can_be_resent?).to be(false)
    end
  end

  describe '#can_be_resent_by_seller?' do
    it 'is true only for an invoice the seller issued on an order, and only while the store emails buyers' do
      seller = create(:seller, store: store)
      order.update_columns(seller_id: seller.id)
      own = build(:invoice, order: order.reload)
      commission = build(:invoice, :commission, seller_payout: create(:seller_payout, seller: seller, store: store))

      expect(own.can_be_resent_by_seller?).to be(true)
      expect(commission.can_be_resent_by_seller?).to be(false)

      allow(own.store).to receive(:prefers_send_consumer_transactional_emails?).and_return(false)
      expect(own.can_be_resent_by_seller?).to be(false)
    end
  end

  describe 'Spree::Order.missing_invoice' do
    let!(:paid_order) { create(:completed_order_with_totals, store: store).tap { |o| o.update_columns(payment_status: 'paid', status: 'placed') } }

    it 'lists a placed, paid order with no invoice or receipt' do
      expect(Spree::Order.missing_invoice).to include(paid_order)
    end

    it 'leaves out an order with an invoice or receipt' do
      create(:invoice, :receipt, order: paid_order)

      expect(Spree::Order.missing_invoice).not_to include(paid_order)
    end

    it 'still lists an order whose only document is a credit note' do
      invoice = create(:invoice, order: paid_order)
      create(:invoice, :credit_note, order: paid_order, original_invoice: invoice)
      invoice.delete

      expect(Spree::Order.missing_invoice).to include(paid_order)
    end

    it 'lists the invoiced orders on the other side of the filter' do
      invoiced = create(:completed_order_with_totals, store: store)
      create(:invoice, order: invoiced)

      expect(Spree::Order.missing_invoice(false)).to contain_exactly(invoiced)
      expect(Spree::Order.ransack(missing_invoice: 'false').result).to contain_exactly(invoiced)
    end

    it 'ignores unpaid orders' do
      paid_order.update_columns(payment_status: 'authorized')

      expect(Spree::Order.missing_invoice).not_to include(paid_order)
    end

    it 'is not confused by commission invoices, which have no order' do
      create(:invoice, :commission, seller_payout: create(:seller_payout, store: store))

      expect(Spree::Order.missing_invoice).to include(paid_order)
    end
  end
end
