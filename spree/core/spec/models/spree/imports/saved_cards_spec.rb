require 'spec_helper'

RSpec.describe Spree::Imports::SavedCards, type: :model do
  let(:store) { @default_store }
  let(:payment_method) { create(:credit_card_payment_method, store: store) }
  let(:import) { create(:saved_cards_import, store: store, payment_method: payment_method) }

  it 'links cards with its own row processor, under the customers and settings permissions' do
    expect(import.row_processor_class).to eq(Spree::Imports::RowProcessors::SavedCard)
    expect(import.model_class).to eq(Spree::CreditCard)
    expect(described_class.required_scope).to eq(:customers)
    expect(described_class.additional_required_scopes).to eq([:settings])
    expect(described_class.revertable?).to be(true)
    expect(import.schema_fields.pluck(:name)).not_to include('payment_method', 'number', 'verification_value')
  end

  describe 'validations' do
    it 'reads the payment method through the store' do
      import.payment_method = create(:credit_card_payment_method, store: create(:store))
      expect(import.payment_method).to be_nil
    end

    it 'needs a payment method that can confirm saved cards' do
      expect(build(:saved_cards_import, store: store, payment_method: nil)).not_to be_valid

      check = build(:saved_cards_import, store: store, payment_method: create(:check_payment_method, store: store))
      expect(check).not_to be_valid
      expect(check.errors[:payment_method]).to be_present
    end

    it 'needs an importer who may manage payment methods and customers' do
      staff = create(:admin_user, :without_admin_role)
      import = build(:saved_cards_import, store: store, payment_method: payment_method, user: staff)

      expect(import).not_to be_valid
      expect(import.errors[:payment_method]).to be_present
    end

    it "is the operator's alone" do
      import = build(:saved_cards_import, :for_seller, store: store, payment_method: payment_method)

      expect(import).not_to be_valid
      expect(import.errors[:seller]).to be_present
    end

    it 'refuses a file with a card number or security code column' do
      blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("email,Card Number,CVC\njane@example.com,4242424242424242,123\n"),
                                                    filename: 'cards.csv', content_type: 'text/csv')
      import = described_class.new(store: store, user: create(:admin_user), payment_method: payment_method)
      import.attachment.attach(blob)

      expect(import).not_to be_valid
      expect(import.errors[:attachment]).to be_present
    end

    it 'refuses a file with a card number under any header, and removes the file' do
      blob = ActiveStorage::Blob.create_and_upload!(
        io: StringIO.new("email,customer_profile_id,payment_profile_id,Notes\njane@example.com,cus_1,pm_1,old card 4111-1111-1111-1111\n"),
        filename: 'cards.csv', content_type: 'text/csv'
      )
      import = described_class.new(store: store, user: create(:admin_user), payment_method: payment_method)
      import.attachment.attach(blob)

      expect { expect(import).not_to be_valid }.to have_enqueued_job(ActiveStorage::PurgeJob).with(blob)
      expect(import.errors.details[:attachment]).to include(error: :card_data_columns)
    end

    it 'refuses a file whose headers name card data in other words' do
      ['Credit Card Number', 'card_cvv', 'Card Security Code', 'Card #'].each do |header|
        blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("email,#{header}\njane@example.com,x\n"),
                                                      filename: 'cards.csv', content_type: 'text/csv')
        import = described_class.new(store: store, user: create(:admin_user), payment_method: payment_method)
        import.attachment.attach(blob)

        expect(import).not_to be_valid, header
      end
    end

    it 'never reads a file past the import size limit' do
      allow(Spree::Config).to receive(:max_import_file_size).and_return(10)
      blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("email,customer_profile_id\njane@example.com,cus_1\n"),
                                                    filename: 'cards.csv', content_type: 'text/csv')
      import = described_class.new(store: store, user: create(:admin_user), payment_method: payment_method)
      import.attachment.attach(blob)
      allow(blob).to receive(:open)

      expect(import).not_to be_valid
      expect(blob).not_to have_received(:open)
    end

    it 'refuses a file it cannot read' do
      blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("email,customer_profile_id\n\"jane@example.com,cus_1\n"),
                                                    filename: 'cards.csv', content_type: 'text/csv')
      import = described_class.new(store: store, user: create(:admin_user), payment_method: payment_method)
      import.attachment.attach(blob)

      expect(import).not_to be_valid
      expect(import.errors.details[:attachment]).to include(error: :unreadable_card_file)
    end

    it 'accepts a file whose digit runs are not card numbers' do
      blob = ActiveStorage::Blob.create_and_upload!(
        # The phone numbers read as a Luhn-valid Visa number only when joined.
        io: StringIO.new("email,customer_profile_id,payment_profile_id,Phones\n" \
                         "jane-1765900000000@example.com,cus_1,pm_1,\"415-555-0107, 415-555-0101\"\n"),
        filename: 'cards.csv', content_type: 'text/csv'
      )
      import = described_class.new(store: store, user: create(:admin_user), payment_method: payment_method)
      import.attachment.attach(blob)

      expect(import).to be_valid
    end
  end

  describe '#row_data' do
    before do
      Spree.import_start_mapping_workflow.call(import: import)
      import.mappings.find_by!(schema_field: 'email').update!(file_column: 'Email')
      import.mappings.find_by!(schema_field: 'payment_profile_id').update!(file_column: 'Card')
    end

    it 'stores only mapped columns, and removes anything that looks like a card number' do
      row = CSV::Row.new(%w[Email Card Notes], ['jane 4111111111111111@example.com', '4242 4242 4242 4242', 'PAN 4111111111111111'])

      expect(import.row_data(row)).to eq('Email' => described_class::REDACTED, 'Card' => described_class::REDACTED)
    end

    it 'keeps digit runs that are not card numbers' do
      row = CSV::Row.new(%w[Email Card], ['jane-1765900000000@example.com', '1234567890123'])

      expect(import.row_data(row)).to eq('Email' => 'jane-1765900000000@example.com', 'Card' => '1234567890123')
    end

    it 'removes card numbers written with any separators or full-width digits' do
      %w[4111.1111.1111.1111 4111/1111/1111/1111 4111_1111_1111_1111 ４１１１１１１１１１１１１１１１].push('4111  1111  1111  1111').each do |number|
        row = CSV::Row.new(%w[Email Card], ['jane@example.com', number])

        expect(import.row_data(row)['Card']).to eq(described_class::REDACTED), number
      end
    end

    it 'removes a card number followed or preceded by other digits' do
      ['4111111111111111 123', '12 4111 1111 1111 1111', '4111-1111-1111-1111 737'].each do |value|
        row = CSV::Row.new(%w[Email Card], ['jane@example.com', value])

        expect(import.row_data(row)['Card']).to eq(described_class::REDACTED), value
      end
    end

    it 'removes a provider id that holds more than an id' do
      row = CSV::Row.new(%w[Email Card], ['jane@example.com', 'pm_1; 737'])

      expect(import.row_data(row)['Card']).to eq(described_class::INVALID)
    end

    it 'removes a value that does not fit its field, such as a security code mapped to the month' do
      import.mappings.find_by!(schema_field: 'month').update!(file_column: 'Month')
      import.mappings.find_by!(schema_field: 'last_digits').update!(file_column: 'Last4')
      row = CSV::Row.new(%w[Email Card Month Last4], ['jane@example.com', 'pm_1', '737', '1111'])

      expect(import.row_data(row)).to eq('Email' => 'jane@example.com', 'Card' => 'pm_1', 'Month' => described_class::INVALID,
                                         'Last4' => '1111')
    end
  end

  describe 'processing a file' do
    let(:customer) { create(:customer, email: 'jane@example.com', password: nil, password_confirmation: nil) }
    let(:import) do
      csv = "email,customer_profile_id,payment_profile_id,Notes\n" \
            "jane@example.com,BGS-CUS-#{customer.id},BGS-CARD-#{customer.id},Visa ending 1111\n"
      create(:saved_cards_import, store: store, payment_method: payment_method, csv: csv, preferred_inline: true)
    end

    it 'links the cards and stores no unmapped column' do
      Spree.import_start_mapping_workflow.call(import: import)
      Spree.import_complete_mapping_workflow.call(import: import)

      row = import.rows.sole
      expect(row).to be_completed
      expect(row.data_json.keys).to contain_exactly('email', 'customer_profile_id', 'payment_profile_id')
      expect(row.item).to eq(customer.credit_cards.sole)
      expect(row.item.import_id).to eq(import.id)
    end
  end

  describe '#revert_item' do
    let(:customer) { create(:customer) }
    let(:card) do
      create(:credit_card, customer: customer, payment_method: payment_method, gateway_payment_profile_id: 'pm_1',
                           gateway_customer_profile_id: 'cus_1', import: import)
    end

    it 'removes a card the import linked, for good' do
      expect(import.revert_item(card)).to eq(:reverted)
      expect(Spree::CreditCard.with_deleted.exists?(card.id)).to be(false)
    end

    it 'keeps a card a payment used' do
      create(:payment, source: card, payment_method: payment_method)

      expect(import.revert_item(card)).to eq(:used_by_payment)
      expect(card.reload).to be_present
    end

    it 'keeps a card that was linked before the import' do
      card.update_columns(import_id: nil)

      expect(import.revert_item(card)).to eq(:already_linked)
      expect(card.reload).to be_present
    end
  end
end
