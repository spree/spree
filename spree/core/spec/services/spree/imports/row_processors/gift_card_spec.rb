require 'spec_helper'

RSpec.describe Spree::Imports::RowProcessors::GiftCard, type: :service do
  include ActiveJob::TestHelper

  let(:store) { @default_store }
  let(:import) { create(:gift_cards_import, store: store) }
  let(:csv_row_headers) { Spree::ImportSchemas::GiftCards.new.headers }
  let!(:customer) { create(:user, email: 'ada@example.com') }

  before do
    Spree.import_start_mapping_workflow.call(import: import)
  end

  def process(attrs, on: import)
    row = create(:import_row, import: on, data: csv_row_headers.index_with { |header| attrs[header] }.to_json)
    described_class.new(row).process!
  end

  # A row as Spree's own gift card export writes it.
  let(:exported) do
    { 'code' => 'ABC123XYZ', 'amount' => '$50.00', 'amount_used' => '$20.00', 'amount_remaining' => '$30.00',
      'currency' => 'USD', 'expires_at' => '2027-06-30', 'customer_email' => 'Ada@Example.com' }
  end

  it "creates a card from the export's own columns, money formatted as the export writes it" do
    gift_card = process(exported)

    expect(gift_card).to have_attributes(
      code: 'abc123xyz', amount: 50, amount_used: 20, currency: 'USD', status: 'partially_redeemed',
      expires_at: Date.new(2027, 6, 30), customer: customer, import: import, created_by: import.user
    )
  end

  it 'reads amounts in the formats each currency is written in, and plain decimals' do
    expect(process(exported.merge('code' => 'A1', 'amount' => '$1,250.00', 'amount_used' => '0')).amount).to eq(1250)
    expect(process(exported.merge('code' => 'A2', 'amount' => '1.250,50 €', 'amount_used' => '', 'amount_remaining' => '',
                                  'currency' => 'EUR')).amount).to eq(BigDecimal('1250.5'))
    expect(process(exported.merge('code' => 'A3', 'amount' => '75.5', 'amount_used' => nil)).amount).to eq(BigDecimal('75.5'))
    # An English-locale export writes euros with English separators.
    expect(process(exported.merge('code' => 'A4', 'amount' => '€1,250.00', 'amount_used' => '', 'amount_remaining' => '',
                                  'currency' => 'EUR')).amount).to eq(1250)
    expect(process(exported.merge('code' => 'A5', 'amount' => '10,50', 'amount_used' => '0')).amount).to eq(BigDecimal('10.5'))
  end

  it 'reads a lone mark after more digits than the currency has decimals as a thousands separator' do
    allow_any_instance_of(Spree::Store).to receive(:supported_currencies_list).
      and_return(%w[USD JPY].map { |code| Money::Currency.find(code) })

    yen = process(exported.merge('code' => 'Y1', 'amount' => '1.000 ¥', 'amount_used' => '', 'amount_remaining' => '',
                                 'currency' => 'JPY'))

    expect(yen.amount).to eq(1000)
    expect { process(exported.merge('code' => 'Y2', 'amount' => '75.5', 'amount_used' => '', 'currency' => 'JPY')) }.
      to raise_error(ArgumentError, /must be a number/)
  end

  it 'refuses an amount with a sign on either side' do
    expect { process(exported.merge('amount' => '50.00-')) }.to raise_error(ArgumentError, /must be a number/)
    expect { process(exported.merge('amount' => '-50.00')) }.to raise_error(ArgumentError, /must be a number/)
    expect { process(exported.merge('amount' => '+50.00')) }.to raise_error(ArgumentError, /must be a number/)
    expect { process(exported.merge('amount' => '50.00+')) }.to raise_error(ArgumentError, /must be a number/)
    expect { process(exported.merge('amount_remaining' => '30.00-', 'amount_used' => nil)) }.
      to raise_error(ArgumentError, /must be a number/)
  end

  it 'links the row to the card it issued in the same commit' do
    row = create(:import_row, import: import, data: csv_row_headers.index_with { |header| exported[header] }.to_json)

    gift_card = described_class.new(row).process!

    expect(row.reload.item).to eq(gift_card)
  end

  it 'finds the card a retried row already issued, when the row has no code or source id' do
    row = create(:import_row, import: import,
                              data: csv_row_headers.index_with { |header| exported.merge('code' => nil)[header] }.to_json)
    gift_card = described_class.new(row).process!

    expect { described_class.new(row.reload).process! }.not_to change(Spree::GiftCard, :count)
    expect(row.reload.item).to eq(gift_card)
  end

  it 'links no customer when the key that started the import may not read customers' do
    import.update!(preferred_delegated_permissions: [])

    expect(process(exported).customer).to be_nil
  end

  it 'works out the amount used from the amount remaining' do
    gift_card = process(exported.merge('amount_used' => nil, 'amount_remaining' => '12.50'))

    expect(gift_card.amount_used).to eq(BigDecimal('37.5'))
  end

  it 'marks a fully spent card redeemed' do
    expect(process(exported.merge('amount_used' => '50', 'amount_remaining' => nil))).to be_redeemed
  end

  it 'keeps a card the file says is canceled canceled, whatever its balance' do
    expect(process(exported.merge('status' => 'Canceled'))).to be_canceled
    expect(process(exported.merge('code' => 'LIVE1', 'status' => 'partially_redeemed'))).to be_partially_redeemed
  end

  it 'generates a code when the row has none' do
    expect(process(exported.merge('code' => nil)).code).to be_present
  end

  it 'leaves the card unlinked when the email names no customer, and a matched card with its customer' do
    expect(process(exported.merge('code' => 'NEW1', 'customer_email' => 'nobody@example.com')).customer).to be_nil

    process(exported)
    expect(process(exported.merge('customer_email' => 'nobody@example.com')).customer).to eq(customer)
  end

  it 'matches a card on its code and updates its balance and expiry' do
    gift_card = process(exported)

    again = process(exported.merge('code' => 'abc123xyz', 'amount_used' => '35', 'amount_remaining' => nil, 'expires_at' => '2028-01-01'))

    expect(again).to eq(gift_card)
    expect(again.reload).to have_attributes(amount_used: 35, expires_at: Date.new(2028, 1, 1))
    expect(Spree::GiftCard.count).to eq(1)

    without_expiry = create(:gift_cards_import, store: store).tap { |other| Spree.import_start_mapping_workflow.call(import: other) }
    without_expiry.mappings.find_by!(schema_field: 'expires_at').update!(file_column: nil)
    process(exported.merge('expires_at' => nil), on: without_expiry)

    expect(gift_card.reload.expires_at).to eq(Date.new(2028, 1, 1))

    without_balance = create(:gift_cards_import, store: store).tap { |other| Spree.import_start_mapping_workflow.call(import: other) }
    without_balance.mappings.where(schema_field: %w[amount_used amount_remaining]).find_each { |mapping| mapping.update!(file_column: nil) }
    process(exported.merge('amount_used' => nil, 'amount_remaining' => nil), on: without_balance)

    expect(gift_card.reload).to have_attributes(amount_used: 20, status: 'partially_redeemed')
  end

  it 'restates the amount of a card whose spending came from the old platform' do
    gift_card = process(exported)

    again = process(exported.merge('amount' => '150', 'amount_used' => '20', 'amount_remaining' => nil))

    expect(again).to eq(gift_card)
    expect(again.reload.amount).to eq(150)
  end

  context 'with a source id' do
    let(:shopify_row) { exported.merge('code' => nil, 'source_id' => '7012345') }

    it 'keeps the id as an external reference and finds the card through it, keeping its code' do
      gift_card = process(shopify_row)
      code = gift_card.code

      again = process(shopify_row.merge('amount_used' => '45', 'amount_remaining' => nil))

      expect(gift_card.external_id_for('import')).to eq('7012345')
      expect(again).to eq(gift_card)
      expect(again.reload).to have_attributes(code: code, amount_used: 45)
    end

    it 'finds by its code a card an earlier import matched without a source id, and gives it the reference' do
      gift_card = process(exported)

      again = process(exported.merge('source_id' => '7012345'))

      expect(again).to eq(gift_card)
      expect(gift_card.external_id_for('import')).to eq('7012345')
    end
  end

  it 'refuses to change the balance of a card spent in this store since it was imported' do
    gift_card = process(exported)
    create(:store_credit, originator: gift_card, customer: customer, amount: 5)

    expect { process(exported.merge('amount_used' => '0')) }.to raise_error(ArgumentError, /used in this store/)
  end

  it 'refuses an amount that is not above zero, or a balance outside it' do
    expect { process(exported.merge('amount' => '0')) }.to raise_error(ArgumentError, /above zero/)
    expect { process(exported.merge('amount_used' => '60')) }.to raise_error(ArgumentError, /between zero/)
    expect { process(exported.merge('amount_used' => '(5.00)')) }.to raise_error(ArgumentError, /must be a number/)
  end

  it 'refuses a row from someone who may not issue gift cards' do
    allow(import.current_ability).to receive(:can?).with(:create, Spree::GiftCard).and_return(false)

    expect { process(exported) }.to raise_error(ArgumentError, /permission to issue gift cards/)
  end
end
