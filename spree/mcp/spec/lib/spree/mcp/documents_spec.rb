require 'spec_helper'

RSpec.describe Spree::Mcp::Documents do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { spree_orders(:placed) }
  let(:issuer) { Spree::BusinessEntity.create!(store: store, name: 'Acme Trading GmbH') }
  # Bytes no text encoding accepts, as a real PDF's compressed streams are.
  let(:pdf) { "%PDF-1.4\n\xFF\xFE\x00\xC3\x28 binary\n%%EOF\n".b }

  # A file is fetched from the Admin API's own download endpoint, so the
  # context carries the credential a real request would.
  def context_for(scopes, store: self.store)
    key = Spree::ApiKey.create!(
      name: "API key #{SecureRandom.hex(3)}",
      server_side: false,
      key_type: 'secret',
      store: store,
      scopes: scopes
    )

    Spree::AgentTools::Context.new(
      store: store, api_key: key, granted_scopes: scopes,
      request_headers: { 'HTTP_X_SPREE_API_KEY' => key.plaintext_token, 'HTTP_HOST' => 'www.example.com' }
    )
  end

  def invoice_with(bytes, owner = { order: order })
    Spree::Invoice.create!(
      **owner,
      store: store,
      issuer: issuer,
      kind: 'invoice',
      source: 'uploaded',
      number: "INV-#{SecureRandom.hex(3)}",
      issued_on: Date.current,
      currency: 'USD',
      total: 100,
      file: { io: StringIO.new(bytes), filename: 'FV-2026-0042.pdf', content_type: 'application/pdf' }
    )
  end

  def document_with(bytes, filename:, content_type:)
    Spree::OrderDocument.create!(
      order: order,
      store: store,
      label: 'Signed purchase order',
      file: { io: StringIO.new(bytes), filename: filename, content_type: content_type }
    )
  end

  def invoice_uri(invoice)
    "spree+invoice://#{invoice.prefixed_id}"
  end

  def document_uri(document, order: self.order)
    "spree+order-document://#{order.prefixed_id}/#{document.prefixed_id}"
  end

  def read(uri, scopes: ['read_orders'])
    described_class.read(context_for(scopes), uri)
  end

  # A store has thousands of invoices, so none is enumerated: the model is
  # told the shape of the address and finds the id with a search.
  describe 'what is offered' do
    it 'lists no file' do
      invoice_with(pdf)

      expect(described_class.list(context_for(['read_all']))).to be_empty
    end

    it 'offers a template for each kind of file the grant may read' do
      templates = described_class.templates(context_for(['read_orders'])).map(&:to_h)

      expect(templates.pluck(:uriTemplate)).to eq(%w[spree+invoice://{id} spree+order-document://{order_id}/{id}])
      expect(templates.first).to include(name: 'invoice_file', mimeType: 'application/pdf')
    end

    it 'offers none to a grant that cannot read orders' do
      expect(described_class.templates(context_for(['read_products']))).to be_empty
    end
  end

  describe 'an invoice' do
    it 'is returned as the file itself, byte for byte' do
      contents = read(invoice_uri(invoice_with(pdf)))

      expect(contents.size).to eq(1)
      expect(contents.first).to include(uri: a_string_starting_with('spree+invoice://'), mimeType: 'application/pdf')
      expect(contents.first).not_to have_key(:text)
      expect(Base64.strict_decode64(contents.first[:blob])).to eq(pdf)
    end

    it 'is refused without the permission to read orders' do
      expect(read(invoice_uri(invoice_with(pdf)), scopes: ['read_products'])).to be_nil
    end

    it 'is not found in another store' do
      invoice = invoice_with(pdf)
      other_store = Spree::Store.create!(
        name: 'Other Store 1',
        url: 'other1.example.com',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP',
        code: "other-#{SecureRandom.hex(4)}"
      )

      expect(described_class.read(context_for(['read_all'], store: other_store), invoice_uri(invoice))).to be_nil
    end

    # Commission invoices belong to seller payouts, so reading orders does
    # not open them.
    context 'when it is a commission invoice' do
      let(:payout) do
        Spree::SellerPayout.create!(
          seller: spree_sellers(:newcomer),
          currency: 'USD',
          amount: 20,
          provider: 'Spree::PayoutProvider::System',
          store: store
        )
      end
      let(:commission) { invoice_with(pdf, { seller_payout: payout }) }

      it 'is refused without the permission to read payouts' do
        expect(read(invoice_uri(commission), scopes: ['read_orders'])).to be_nil
      end

      it 'is returned with it' do
        contents = read(invoice_uri(commission), scopes: %w[read_orders read_payouts])

        expect(contents.first[:blob]).to be_present
      end
    end

    it 'answers nothing for an id that is not an invoice' do
      expect(read('spree+invoice://inv_missing')).to be_nil
      expect(read('spree+invoice://')).to be_nil
      expect(read("spree+invoice://#{order.prefixed_id}/#{invoice_with(pdf).prefixed_id}")).to be_nil
      expect(read("spree+invoice://#{invoice_with(pdf).prefixed_id}/download")).to be_nil
      expect(read("spree+invoice://#{invoice_with(pdf).prefixed_id}.json")).to be_nil
    end
  end

  # Order documents take more than PDFs, and nothing a model cannot open is
  # dropped silently: text goes as text, every other type as the file under
  # its own type.
  describe 'an order document' do
    it 'returns a PDF as a blob' do
      contents = read(document_uri(document_with(pdf, filename: 'po.pdf', content_type: 'application/pdf')))

      expect(contents.first[:mimeType]).to eq('application/pdf')
      expect(Base64.strict_decode64(contents.first[:blob])).to eq(pdf)
    end

    it 'returns an image as a blob under its own type' do
      png = "\x89PNG\r\n\x1A\n\x00\x00\x00\rIHDR".b
      contents = read(document_uri(document_with(png, filename: 'scan.png', content_type: 'image/png')))

      expect(contents.first[:mimeType]).to eq('image/png')
      expect(Base64.strict_decode64(contents.first[:blob])).to eq(png)
    end

    it 'returns a spreadsheet as a blob under its own type' do
      type = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'
      document = document_with("PK\x03\x04 sheet".b, filename: 'prices.xlsx', content_type: type)
      # The type is decided from the bytes, and these are not a real workbook.
      document.file.blob.update!(content_type: type)

      contents = read(document_uri(document))

      expect(contents.first[:mimeType]).to eq(type)
      expect(contents.first[:blob]).to be_present
    end

    it 'returns a CSV as text' do
      contents = read(document_uri(document_with("sku,quantity\nA-1,12\n", filename: 'lines.csv', content_type: 'text/csv')))

      expect(contents.first).to eq(uri: contents.first[:uri], mimeType: 'text/csv', text: "sku,quantity\nA-1,12\n")
      expect(contents.first[:text].encoding).to eq(Encoding::UTF_8)
    end

    # A browser on a machine with Excel declares a `.csv` as a workbook, and
    # the declared type is the one stored.
    it 'returns a CSV that was declared as an Excel file as text' do
      document = document_with("sku,quantity\nA-1,12\n", filename: 'lines.csv', content_type: 'application/vnd.ms-excel')
      expect(document.file.content_type).to eq('application/vnd.ms-excel')

      contents = read(document_uri(document))

      expect(contents.first).to include(mimeType: 'text/csv', text: "sku,quantity\nA-1,12\n")
    end

    it 'returns a PDF as a blob whatever its filename says' do
      # Below the file's size, so treating it as a CSV would refuse it.
      stub_const('Spree::Mcp::Exports::MAX_INLINE_BYTES', 1)

      contents = read(document_uri(document_with(pdf, filename: 'scan.csv', content_type: 'application/pdf')))

      expect(contents.first[:mimeType]).to eq('application/pdf')
      expect(Base64.strict_decode64(contents.first[:blob])).to eq(pdf)
    end

    # JSON carries only UTF-8, so a CSV saved from a spreadsheet in a legacy
    # encoding still arrives, as the bytes it is.
    it 'returns a CSV that is not UTF-8 as a blob' do
      latin = "name\nJos\xE9\n".b
      contents = read(document_uri(document_with(latin, filename: 'names.csv', content_type: 'text/csv')))

      expect(contents.first[:mimeType]).to eq('text/csv')
      expect(Base64.strict_decode64(contents.first[:blob])).to eq(latin)
    end

    it 'holds a CSV to the cap on text' do
      stub_const('Spree::Mcp::Exports::MAX_INLINE_BYTES', 1)

      contents = read(document_uri(document_with("sku\nA-1\n", filename: 'lines.csv', content_type: 'text/csv')))

      expect(contents.first[:text]).to include('lines.csv', 'too large')
    end

    it 'is refused without the permission to read orders' do
      document = document_with(pdf, filename: 'po.pdf', content_type: 'application/pdf')

      expect(read(document_uri(document), scopes: ['read_products'])).to be_nil
    end

    it 'is not found under an order it does not belong to' do
      document = document_with(pdf, filename: 'po.pdf', content_type: 'application/pdf')
      another_order = spree_orders(:other_placed)

      expect(read(document_uri(document, order: another_order))).to be_nil
      expect(read("spree+order-document://#{document.prefixed_id}")).to be_nil
    end

    it 'is not found in another store' do
      document = document_with(pdf, filename: 'po.pdf', content_type: 'application/pdf')
      other_store = Spree::Store.create!(
        name: 'Other Store 2',
        url: 'other2.example.com',
        mail_from_address: 'no-reply@example.com',
        default_currency: 'USD',
        supported_currencies: 'USD,EUR,GBP',
        code: "other-#{SecureRandom.hex(4)}"
      )

      expect(described_class.read(context_for(['read_all'], store: other_store), document_uri(document))).to be_nil
    end
  end

  # An upload may be 10 MB, and base64 adds a third. Past the cap the model
  # is told the size and where the merchant gets the file, never handed part
  # of it.
  it 'describes a file too large to return instead of returning it' do
    invoice = invoice_with(pdf)
    stub_const("#{described_class}::MAX_BLOB_BYTES", 1)

    contents = read(invoice_uri(invoice))

    expect(contents.first[:mimeType]).to eq('text/plain')
    expect(contents.first[:text]).to include('FV-2026-0042.pdf', 'too large', 'dashboard')
    expect(contents.first).not_to have_key(:blob)
  end

  it 'says so when the stored file is gone, rather than returning an empty one' do
    invoice = invoice_with(pdf)
    invoice.file.blob.service.delete(invoice.file.blob.key)

    contents = read(invoice_uri(invoice))

    expect(contents.first[:mimeType]).to eq('text/plain')
    expect(contents.first[:text]).to eq('FV-2026-0042.pdf could not be read from storage. Download it from the dashboard instead.')
  end

  it 'leaves another scheme to its own source' do
    expect(read("spree+export://#{invoice_with(pdf).prefixed_id}")).to be_nil
  end
end
