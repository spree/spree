# Behavior of Spree::Purchase::PurchaseOrder, run against both hosts — the
# buyer's reference has to mean the same thing on the cart they fill in and on
# the order it becomes.
#
# Define `purchase` in the including group: a saved cart or order.
#
# @param factory [Symbol] @deprecated the host's factory, used when there is no `purchase`
shared_examples_for 'a purchase carrying a PO reference' do |factory: nil|
  subject(:purchase) { FactoryBot.create(factory) } if factory

  describe '#po_number' do
    it 'strips surrounding whitespace a buyer pasted in' do
      purchase.update!(po_number: "  PO-4471\n")

      expect(purchase.reload.po_number).to eq('PO-4471')
    end

    it 'stores a blank reference as nothing rather than an empty string' do
      purchase.update!(po_number: '   ')

      expect(purchase.reload.po_number).to be_nil
    end
  end

  describe '#po_number_required?' do
    it 'is false without a company' do
      expect(purchase.po_number_required?).to be(false)
    end

    context 'with a company that demands one' do
      let(:company) do
        Spree::Company.create!(store: purchase.store, name: 'Acme', po_number_required: true)
      end

      # A cart reads its company only while the buyer belongs to it.
      before do
        customer = purchase.customer || Spree.customer_class.create!(store: purchase.store, email: 'po-buyer@example.com')
        Spree::CompanyMembership.create!(company: company, customer: customer)
        purchase.update_columns(customer_id: customer.id, company_id: company.id)
      end

      it 'is true' do
        expect(purchase.reload.po_number_required?).to be(true)
      end
    end

    context 'with a company that does not' do
      let(:company) { Spree::Company.create!(store: purchase.store, name: 'Acme') }

      # A cart reads its company only while the buyer belongs to it.
      before do
        customer = purchase.customer || Spree.customer_class.create!(store: purchase.store, email: 'po-buyer@example.com')
        Spree::CompanyMembership.create!(company: company, customer: customer)
        purchase.update_columns(customer_id: customer.id, company_id: company.id)
      end

      it 'is false' do
        expect(purchase.reload.po_number_required?).to be(false)
      end
    end
  end

  describe '#po_document' do
    it 'accepts a PDF' do
      purchase.po_document.attach(
        io: StringIO.new('%PDF-1.4 purchase order'),
        filename: 'po.pdf',
        content_type: 'application/pdf'
      )

      expect(purchase).to be_valid
      expect(purchase.po_document).to be_attached
    end

    # Spoofing protection is the point: the bytes decide, not the header the
    # uploader sent.
    it 'refuses an executable dressed up as a PDF' do
      purchase.po_document.attach(
        io: StringIO.new("#!/bin/sh\nrm -rf /"),
        filename: 'po.pdf',
        content_type: 'application/pdf'
      )

      expect(purchase).not_to be_valid
      expect(purchase.errors[:po_document]).to be_present
    end

    it 'refuses a file over the size cap' do
      oversized = 'a' * (Spree::Purchase::PurchaseOrder::MAX_PO_DOCUMENT_SIZE + 1)
      purchase.po_document.attach(
        io: StringIO.new(oversized), filename: 'po.pdf', content_type: 'application/pdf'
      )

      expect(purchase).not_to be_valid
      expect(purchase.errors[:po_document]).to be_present
    end

    # A direct upload declares its size before sending any bytes, so the
    # recorded byte_size is the uploader's claim, not a measurement. Trusting
    # it would let an under-declared file past every size check.
    it 'refuses a file whose stored bytes exceed the cap despite a small declared size' do
      oversized = 'a' * (Spree::Purchase::PurchaseOrder::MAX_PO_DOCUMENT_SIZE + 1024)
      blob = ActiveStorage::Blob.create_and_upload!(
        io: StringIO.new(oversized), filename: 'po.pdf', content_type: 'application/pdf',
        service_name: Spree.private_storage_service_name
      )
      blob.update_column(:byte_size, 5)

      purchase.po_document.attach(blob)

      expect(purchase).not_to be_valid
      expect(purchase.errors[:po_document].join).to include('larger than')
    end

    it 'is stored privately' do
      purchase.po_document.attach(
        io: StringIO.new('%PDF-1.4'), filename: 'po.pdf', content_type: 'application/pdf'
      )

      expect(purchase.po_document.blob.service_name).to eq(Spree.private_storage_service_name.to_s)
    end
  end
end
