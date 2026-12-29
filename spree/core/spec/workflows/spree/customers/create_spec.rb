require 'spec_helper'

RSpec.describe Spree::Customers::Create do
  use_record_fixtures

  let(:store) { @default_store }

  before { Spree.hooks.clear! }
  after { Spree.hooks.clear! }

  describe 'with a company' do
    def sign_up(company, email: 'founder@customer.com')
      described_class.call(store: store, email: email, password: 'password123', company: company)
    end

    let(:published) { [] }

    before do
      allow(Spree::Events).to receive(:enabled?).and_return(true)
      allow(Spree::Events).to receive(:publish) { |name, *| published << [name, ApplicationRecord.current_transaction.open?] }
    end

    it 'registers the company with the account as its Admin' do
      result = sign_up({ name: 'Acme Trading', registration: { vat_number: 'PL123' } })

      expect(result).to be_success
      company = store.companies.find_by!(name: 'Acme Trading')
      expect(company.registered_by).to eq(result.value)
      expect(company.memberships.sole).to have_attributes(customer: result.value, role: company.admin_role)
      expect(company.metadata['registration']).to eq('vat_number' => 'PL123')
    end

    it 'announces the company only once the account is committed' do
      sign_up({ name: 'Acme Trading' })

      expect(published).to include(['company.registered', false])
    end

    it 'keeps no account when the company is refused, and announces nothing' do
      result = sign_up({ name: '' })

      expect(result).to be_failure
      expect(result.error.value.messages).to eq('company.name': ["can't be blank"])
      expect(Spree.customer_class.find_by(email: 'founder@customer.com')).to be_nil
      expect(published.map(&:first)).not_to include('company.registered', 'customer.created')
    end

    it 'keeps no account when a hook refuses the business' do
      Spree.hooks.register('companies.register.validate') { |workflow| workflow.reject!('not in our trade') }

      result = sign_up({ name: 'Acme Trading' })

      expect(result.error.to_s).to eq('not in our trade')
      expect(Spree.customer_class.find_by(email: 'founder@customer.com')).to be_nil
      expect(store.companies.where(name: 'Acme Trading')).to be_empty
    end
  end

  describe 'self-registration' do
    subject(:result) do
      described_class.call(
        store: store,
        email: 'new@customer.com',
        password: 'password123',
        password_confirmation: 'password123',
        first_name: 'John',
        last_name: 'Snow'
      )
    end

    it 'creates the customer' do
      expect { result }.to change { Spree.customer_class.count }.by(1)

      expect(result).to be_success
      expect(result.value.email).to eq('new@customer.com')
      expect(result.value.first_name).to eq('John')
    end

    it 'refuses a blank password without creating a record' do
      result = described_class.call(store: store, email: 'new@customer.com')

      expect(result).to be_failure
      expect(result.value.errors[:password]).to be_present
      expect(Spree.customer_class.find_by(email: 'new@customer.com')).to be_nil
    end

    it 'creates a password-less account when the caller waives the requirement' do
      result = described_class.call(store: store, email: 'new@customer.com', password_required: false)

      expect(result).to be_success
      expect(result.value.password_digest).to be_blank
      expect(result.value.valid_password?('anything')).to be(false)
    end

    it 'surfaces validation errors on the unsaved record' do
      result = described_class.call(store: store, email: '', password: 'password123')

      expect(result).to be_failure
      expect(result.value.errors[:email]).to be_present
    end

    it 'links a pre-existing newsletter subscriber to the new account' do
      subscriber = Spree::NewsletterSubscriber.create!(email: 'new@customer.com', store: store)

      expect(result).to be_success
      expect(subscriber.reload.customer_id).to eq(result.value.id)
    end

    it 'propagates verified newsletter opt-in onto the customer' do
      Spree::NewsletterSubscriber.create!(email: 'new@customer.com', store: store, verified_at: Time.current)

      expect(result.value.accepts_email_marketing).to be(true)
    end

    it 'lets a validate handler reject the registration' do
      Spree.hooks.register('customers.create.validate') do |workflow|
        workflow.reject!('disposable emails are not accepted') if workflow.customer.email.end_with?('@customer.com')
      end

      expect(result).to be_failure
      expect(result.error.to_s).to eq('disposable emails are not accepted')
      expect(Spree.customer_class.find_by(email: 'new@customer.com')).to be_nil
    end

    it 'dispatches after_create with the persisted customer' do
      seen = nil
      Spree.hooks.register('customers.create.after_create') { |workflow| seen = workflow.customer }

      expect(result).to be_success
      expect(seen).to eq(result.value)
      expect(seen).to be_persisted
    end
  end

  describe 'custom fields at registration' do
    let!(:definition) do
      create_custom_field_definition(
        resource_type: Spree.customer_class.name,
        label: 'User Preference',
        store: store,
        namespace: 'profile',
        key: 'gender',
        storefront_writable: true,
        validations: { required: true }
      )
    end

    def register(custom_fields)
      described_class.call(store: store, email: 'new@customer.com', password: 'password123', custom_fields: custom_fields)
    end

    it 'writes the values with the account' do
      result = register([{ key: 'profile.gender', value: 'female' }])

      expect(result).to be_success
      expect(result.value.get_custom_field('profile.gender').value).to eq('female')
    end

    it 'refuses a registration missing a required field, creating no account' do
      result = nil

      expect { result = register([]) }.not_to change(Spree.customer_class, :count)
      expect(result).to be_failure
      expect(result.value.errors.attribute_names.map(&:to_s)).to include(a_string_starting_with('custom_fields.'))
    end

    it 'leaves no account behind when a value is refused' do
      create_custom_field_definition(
        resource_type: Spree.customer_class.name,
        field_type: 'Spree::CustomFields::Number',
        key: 'priority',
        label: 'Priority',
        store: store,
        namespace: 'profile',
        storefront_writable: true,
        validations: { max: 10 }
      )

      expect { register([{ key: 'profile.gender', value: 'female' }, { key: 'profile.priority', value: '11' }]) }.
        not_to change(Spree.customer_class, :count)
    end

    it 'does not ask flows that render no fields' do
      expect(described_class.call(store: store, email: 'new@customer.com', password: 'password123')).to be_success
    end
  end

  describe 'checkout account creation (order:)' do
    subject(:result) { described_class.call(store: store, order: order) }

    let(:address) { spree_addresses(:home).tap { |address| address.update!(firstname: 'John', lastname: 'Snow') } }
    let(:order) do
      spree_orders(:placed).tap { |order| order.update!(bill_address: address, ship_address: address, customer: nil, email: 'new@customer.com') }
    end

    it 'creates the customer from the order' do
      expect { result }.to change { Spree.customer_class.count }.by(1)

      customer = result.value
      expect(customer.email).to eq(order.email)
      expect(customer.first_name).to eq(order.bill_address.firstname)
      expect(customer.last_name).to eq(order.bill_address.lastname)
    end

    it 'creates the account password-less, claimable via password reset' do
      expect(result.value.password_digest).to be_blank
    end

    it 'adopts the order addresses' do
      customer = result.value

      expect(customer.ship_address).to eq(order.ship_address)
      expect(customer.bill_address).to eq(order.bill_address)
      expect(order.bill_address.reload.owner_id).to eq(customer.id)
    end

    it 'links the order to the customer' do
      result

      expect(order.reload.customer).to eq(result.value)
    end

    it 'does not adopt an address that belongs to another customer' do
      other_customer = spree_customers(:jane)
      address.update_columns(owner_type: Spree.customer_class.to_s, owner_id: other_customer.id)

      customer = result.value

      expect(address.reload.owner_id).to eq(other_customer.id)
      expect(customer.bill_address_id).to be_nil
      expect(customer.ship_address_id).to be_nil
    end

    it 'carries the marketing opt-in from the order' do
      order.update!(accept_marketing: true)

      expect(result.value.accepts_email_marketing).to be(true)
    end

    context "when only another store's customer has the order email" do
      before { create_customer(email: 'new@customer.com', store: spree_stores(:other)) }

      it "registers a customer in the order's store" do
        expect(result).to be_success
        expect(result.value.store).to eq(order.store)
        expect(order.reload.customer).to eq(result.value)
      end
    end

    context 'when a customer with the order email already exists' do
      let!(:existing_customer) { create_customer(email: 'new@customer.com') }

      it 'links the order to the existing account instead of registering' do
        expect { result }.not_to change { Spree.customer_class.count }

        expect(result).to be_success
        expect(result.value).to eq(existing_customer)
        expect(order.reload.customer).to eq(existing_customer)
      end

      it 'does not run registration policy hooks' do
        Spree.hooks.register('customers.create.validate') { |workflow| workflow.reject!('never') }

        expect(result).to be_success
      end

      # The order is already placed — adopting it must never rewrite what
      # the buyer actually checked out with.
      it 'does not backfill order addresses from the adopting account' do
        existing_customer.update!(bill_address: spree_addresses(:office))
        order.update_columns(bill_address_id: nil)

        expect(result).to be_success
        expect(order.reload.bill_address_id).to be_nil
      end
    end
  end

  # A consent record without a time, a place and a device says only that
  # someone somewhere ticked a box.
  describe 'the evidence kept with an agreement' do
    let(:result) do
      described_class.call(
        store: store,
        email: "signup-#{SecureRandom.hex(4)}@example.com",
        password: 'spree12345',
        accepts_email_marketing: true,
        terms_of_service: '1',
        ip_address: '203.0.113.9',
        user_agent: 'Mozilla/5.0'
      )
    end

    # The row proves which text was accepted, so naming the returns and
    # shipping policies beside it would be evidence of an agreement the
    # checkbox never asked for.
    it 'snapshots the terms document alone, not every policy the store keeps' do
      Spree::Policy.create!(owner: store, name: 'Returns Policy', body: 'Send it back within 30 days.')

      record = Spree::ConsentRecord.find_by(owner: result.value,
                                            purpose: Spree::ConsentRecord::TERMS_OF_SERVICE)

      expect(record.documents.map { |doc| doc['name'] }).to eq(['Terms of Service'])
    end

    it 'records where and from what the person agreed' do
      customer = result.value
      record = Spree::ConsentRecord.find_by(owner: customer,
                                            purpose: Spree::ConsentRecord::TERMS_OF_SERVICE)

      expect(record.ip_address).to eq('203.0.113.9')
      expect(record.user_agent).to eq('Mozilla/5.0')
    end

    it 'keeps the same evidence on the marketing opt-in' do
      customer = result.value
      record = Spree::ConsentRecord.find_by(owner: customer,
                                            purpose: Spree::ConsentRecord::EMAIL_MARKETING)

      expect(record.ip_address).to eq('203.0.113.9')
    end
  end
end
