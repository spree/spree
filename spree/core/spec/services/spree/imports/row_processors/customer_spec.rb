require 'spec_helper'

RSpec.describe Spree::Imports::RowProcessors::Customer, type: :service do
  use_record_fixtures

  subject { described_class.new(row) }

  let(:store) { Spree::Store.default }
  let(:import) { Spree::Imports::Customers.create!(store: store, user: spree_admin_users(:admin), attachment: attachable_fixture('files/customers_import.csv')) }
  let(:row) { Spree::ImportRow.create!(import: import, row_number: 1, data: row_data.to_json) }
  let(:csv_row_headers) { Spree::ImportSchemas::Customers.new.headers }

  before do
    Spree.import_start_mapping_workflow.call(import: import)
  end

  def csv_row_hash(attrs = {})
    csv_row_headers.index_with { |header| attrs[header] }
  end

  context "when only another store's customer has the email" do
    let(:row_data) { csv_row_hash('email' => 'jane.smith@example.com', 'first_name' => 'Jane') }
    let!(:other) do
      Spree.customer_class.create!(
        password: 'secret123',
        last_name: 'Doe',
        email: 'jane.smith@example.com',
        store: spree_stores(:other),
        first_name: 'Other'
      )
    end

    it "creates a customer in the import's store and leaves the other alone" do
      user = subject.process!

      expect(user).not_to eq(other)
      expect(user.store).to eq(store)
      expect(other.reload.first_name).to eq('Other')
    end
  end

  context 'when importing a new customer with all fields' do
    let(:row_data) do
      csv_row_hash(
        'email' => 'jane.smith@example.com',
        'first_name' => 'Jane',
        'last_name' => 'Smith',
        'phone' => '555-0101',
        'accepts_email_marketing' => 'yes',
        'tags' => 'VIP, Wholesale',
        'company' => 'Acme Corp',
        'address1' => '123 Main St',
        'address2' => 'Apt 4',
        'city' => 'New York',
        'province_code' => 'NY',
        'country_code' => 'US',
        'zip' => '10001'
      )
    end

    it 'creates a user with correct attributes' do
      user = subject.process!

      expect(user).to be_persisted
      expect(user.email).to eq 'jane.smith@example.com'
      expect(user.first_name).to eq 'Jane'
      expect(user.last_name).to eq 'Smith'
      expect(user.phone).to eq '555-0101'
      expect(user.accepts_email_marketing).to be true
      expect(user.tag_list).to contain_exactly('VIP', 'Wholesale')
    end

    it 'creates an address' do
      user = subject.process!

      address = user.bill_address
      expect(address).to be_persisted
      expect(address.firstname).to eq 'Jane'
      expect(address.lastname).to eq 'Smith'
      expect(address.company).to eq 'Acme Corp'
      expect(address.address1).to eq '123 Main St'
      expect(address.address2).to eq 'Apt 4'
      expect(address.city).to eq 'New York'
      expect(address.zipcode).to eq '10001'
      expect(address.country.iso).to eq 'US'
      expect(address.state.abbr).to eq 'NY'
    end

    it 'sets ship_address when none exists' do
      user = subject.process!

      expect(user.ship_address).to eq user.bill_address
    end

    it 'links the address back to the customer via owner_id' do
      user = subject.process!

      address = user.bill_address
      expect(address.owner_id).to eq user.id
      expect(user.addresses.reload).to include(address)
    end

    it 'generates a random password for new users' do
      user = subject.process!

      expect(user.password_digest).to be_present
    end
  end

  context 'when importing a customer without address fields' do
    let(:row_data) do
      csv_row_hash(
        'email' => 'maria.garcia@example.com',
        'first_name' => 'Maria',
        'last_name' => 'Garcia',
        'tags' => 'Returning'
      )
    end

    it 'creates a user without an address' do
      user = subject.process!

      expect(user).to be_persisted
      expect(user.email).to eq 'maria.garcia@example.com'
      expect(user.first_name).to eq 'Maria'
      expect(user.last_name).to eq 'Garcia'
      expect(user.bill_address).to be_nil
    end
  end

  context 'when updating an existing customer' do
    let!(:existing_user) do
      Spree.customer_class.create!(password: 'secret123', email: 'jane.smith@example.com', first_name: 'Old', last_name: 'Name')
    end

    let(:row_data) do
      csv_row_hash(
        'email' => 'jane.smith@example.com',
        'first_name' => 'Jane',
        'last_name' => 'Smith',
        'phone' => '555-0101'
      )
    end

    it 'updates the existing user' do
      user = subject.process!

      expect(user.id).to eq existing_user.id
      expect(user.first_name).to eq 'Jane'
      expect(user.last_name).to eq 'Smith'
      expect(user.phone).to eq '555-0101'
    end

    it 'does not overwrite the password' do
      original_password = existing_user.password_digest

      subject.process!

      expect(existing_user.reload.password_digest).to eq original_password
    end
  end

  context 'when accepts_email_marketing has various values' do
    %w[yes true 1 y].each do |truthy_value|
      it "parses '#{truthy_value}' as true" do
        row_data = csv_row_hash('email' => 'test@example.com', 'accepts_email_marketing' => truthy_value)
        row = Spree::ImportRow.create!(import: import, row_number: 1, data: row_data.to_json)
        user = described_class.new(row).process!

        expect(user.accepts_email_marketing).to be true
      end
    end

    %w[no false 0 n].each do |falsy_value|
      it "parses '#{falsy_value}' as false" do
        row_data = csv_row_hash('email' => "test-#{falsy_value}@example.com", 'accepts_email_marketing' => falsy_value)
        row = Spree::ImportRow.create!(import: import, row_number: 1, data: row_data.to_json)
        user = described_class.new(row).process!

        expect(user.accepts_email_marketing).to be false
      end
    end
  end

  context 'with custom field columns' do
    let!(:tier_definition) do
      Spree::CustomFieldDefinition.create!(
        field_type: 'Spree::CustomFields::ShortText',
        storefront_visible: true,
        namespace: 'custom',
        key: 'loyalty_tier',
        label: 'Loyalty tier',
        resource_type: Spree.customer_class.name,
        store: store
      )
    end
    let(:row_data) do
      csv_row_hash('email' => 'tiered@example.com').merge(
        'custom_field.custom.loyalty_tier' => ' Gold ',
        'custom_field.custom.unknown' => 'ignored'
      )
    end

    # Mapped again once the definition exists, and by hand: no file is attached.
    before do
      Spree.import_start_mapping_workflow.call(import: import)
      import.mappings.find_by(schema_field: 'custom_field.custom.loyalty_tier').update!(file_column: 'custom_field.custom.loyalty_tier')
    end

    it 'writes the value on a new customer' do
      user = subject.process!

      expect(user.get_custom_field('custom.loyalty_tier').value).to eq('Gold')
      expect(user.custom_fields.count).to eq(1)
    end

    it 'replaces the value an existing customer has' do
      existing = Spree.customer_class.create!(
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        email: 'tiered@example.com'
      )
      existing.set_custom_field(tier_definition, 'Silver')

      subject.process!

      expect(existing.reload.get_custom_field('custom.loyalty_tier').value).to eq('Gold')
    end

    it 'leaves the value alone when the cell is empty, like the other columns' do
      existing = Spree.customer_class.create!(
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        email: 'tiered@example.com'
      )
      existing.set_custom_field(tier_definition, 'Silver')
      empty_row = Spree::ImportRow.create!(import: import, row_number: 1, data: row_data.merge('custom_field.custom.loyalty_tier' => '').to_json)

      described_class.new(empty_row).process!

      expect(existing.reload.get_custom_field('custom.loyalty_tier').value).to eq('Silver')
    end

    it 'refuses a value that breaks the field\'s rules, and creates no customer' do
      tier_definition.update!(validations: { max: 3 })

      expect { subject.process! }.to raise_error(ActiveRecord::RecordInvalid)
      expect(Spree.customer_class.find_by(email: 'tiered@example.com')).to be_nil
    end
  end

  context 'when email is blank' do
    let(:row_data) { csv_row_hash('email' => '') }

    it 'raises an error' do
      expect { subject.process! }.to raise_error(ArgumentError, 'Email is required')
    end
  end

  context 'when email is malformed' do
    let(:row_data) { csv_row_hash('email' => 'not-an-email') }

    it 'raises a validation error without creating the customer' do
      expect { subject.process! }.to raise_error(ActiveRecord::RecordInvalid, /Email is invalid/)
      expect(Spree.customer_class.find_by(email: 'not-an-email')).to be_nil
    end
  end
end
