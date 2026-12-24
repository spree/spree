require 'spec_helper'

RSpec.describe Spree::OrderDocument, type: :model do
  use_record_fixtures

  let(:order) { spree_orders(:placed) }

  def build_document(**attributes)
    Spree::OrderDocument.new(
      order: order,
      store: order.store,
      label: 'Signed purchase order',
      file: { io: StringIO.new("%PDF-1.4\n%doc\n%%EOF\n"), filename: 'po.pdf', content_type: 'application/pdf' },
      **attributes
    )
  end

  it 'is private to staff by default' do
    document = build_document
    document.save!

    expect(document.customer_visible).to be(false)
  end

  it 'requires a label and a file' do
    document = build_document(label: ' ', file: nil)

    expect(document).not_to be_valid
    expect(document.errors[:label]).to be_present
    expect(document.errors[:file]).to be_present
  end

  it 'refuses a script dressed as a PDF' do
    document = build_document
    document.file.attach(io: StringIO.new("#!/bin/sh\nrm -rf /\n"), filename: 'po.pdf', content_type: 'application/pdf')

    expect(document).not_to be_valid
    expect(document.errors.details[:file]).to include(error: :spree_content_type_not_allowed)
  end

  it 'refuses a direct upload whose bytes never arrived' do
    orphan = ActiveStorage::Blob.create_before_direct_upload!(
      filename: 'po.pdf', byte_size: 12, checksum: 'x' * 22,
      content_type: 'application/pdf', service_name: Spree.private_storage_service_name
    )
    document = Spree::OrderDocument.new(order: order, store: order.store, label: 'PO', file_signed_id: orphan.signed_id)

    expect(document).not_to be_valid
    expect(document.errors.details[:file]).to include(error: :file_upload_incomplete)
  end

  it 'accepts an uploaded file, whose bytes are stored on save' do
    file = Rack::Test::UploadedFile.new(StringIO.new("%PDF-1.4\n%doc\n%%EOF\n"), 'application/pdf', original_filename: 'po.pdf')

    expect(Spree::OrderDocument.new(order: order, store: order.store, label: 'PO', file: file)).to be_valid
  end

  it "refuses hiding the buyer's own upload from them" do
    document = build_document(uploaded_by: spree_customers(:jane), uploaded_by_customer: true, customer_visible: true)
    document.save!

    expect(document.update(customer_visible: false)).to be(false)
  end

  it 'caps how many documents the buyer can add to one order' do
    stub_const('Spree::OrderDocument::MAX_CUSTOMER_UPLOADS', 1)
    build_document(uploaded_by_customer: true, customer_visible: true).save!

    expect(build_document(uploaded_by_customer: true, customer_visible: true)).not_to be_valid
    expect(build_document).to be_valid
  end

  it 'knows when the buyer uploaded it' do
    document = build_document(uploaded_by_customer: true)

    expect(document.uploaded_by_customer?).to be(true)
  end
end
