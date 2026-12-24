require 'spec_helper'

describe Spree::Customer, type: :model do
  use_record_fixtures

  subject(:customer) do
    Spree.customer_class.create!(
      email: 'customer1@example.com',
      first_name: 'Jane',
      last_name: 'Doe',
      password: 'secret-123',
      password_confirmation: 'secret-123'
    )
  end

  describe 'store' do
    it 'takes the current store when none is given' do
      expect(Spree.customer_class.create!(
        email: 'customer2@example.com',
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        store: nil
      ).store).to eq(Spree::Current.store)
    end

    it 'lists only the store\'s own customers' do
      # The other customers belong to the default store.
      own = Spree.customer_class.create!(
        email: 'customer3@example.com',
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        store: spree_stores(:other)
      )
      storeless = spree_customers(:sam)
      storeless.update_column(:store_id, nil)

      expect(described_class.for_store(own.store)).to contain_exactly(own)
    end

    it 'can be given to a customer that has none, but never changed' do
      storeless = spree_customers(:jane)
      storeless.update_column(:store_id, nil)

      expect(storeless.reload.update(store: Spree::Store.default)).to be(true)
      expect(storeless.update(store: spree_stores(:other))).to be(false)
    end

    it 'gives its identities and tags the store it takes' do
      storeless = Spree.customer_class.create!(
        email: 'customer4@example.com',
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        tag_list: ['vip']
      )
      identity = Spree::UserIdentity.create!(provider: 'email', uid: 'user_1', user: storeless)
      storeless.update_column(:store_id, nil)
      identity.update_column(:store_id, nil)
      storeless.taggings.update_all(tenant: nil)

      storeless.reload.update!(first_name: 'Ada')

      expect(identity.reload.store_id).to eq(storeless.store_id)
      expect(storeless.taggings.pluck(:tenant)).to eq([storeless.store_id.to_s])
    end
  end

  describe 'has_secure_password' do
    it 'exposes valid_password? as an alias for authenticate' do
      expect(customer.valid_password?('secret-123')).to be(true)
      expect(customer.valid_password?('wrong')).to be(false)
    end

    it 'allows a customer without a password (admin-created, claim later)' do
      expect(Spree.customer_class.new(
               email: 'customer5@example.com',
               first_name: 'Jane',
               last_name: 'Doe',
               password: nil,
               password_confirmation: nil
             )).to be_valid
    end
  end

  describe 'email' do
    it 'is unique within the store and the base uniqueness scope' do
      validator = described_class.validators_on(:email).find { |candidate| candidate.kind == :uniqueness }

      expect(validator.options).to include(case_sensitive: false, scope: [:store_id, *described_class.spree_base_uniqueness_scope].uniq)
    end

    # Until the upgrade step gives it a store, nobody can take its email first.
    it 'refuses the email of a customer that has no store yet' do
      Spree.customer_class.create!(
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        email: 'ada@example.com'
      ).update_column(:store_id, nil)

      expect(Spree.customer_class.new(
               password: 'secret123',
               first_name: 'Jane',
               last_name: 'Doe',
               email: 'ADA@example.com'
             )).not_to be_valid
      expect(Spree.customer_class.new(
               password: 'secret123',
               first_name: 'Jane',
               last_name: 'Doe',
               email: 'ada@example.com',
               store: spree_stores(:other)
             )).not_to be_valid
    end

    it 'may hold an account in each store' do
      Spree.customer_class.create!(password: 'secret123', first_name: 'Jane', last_name: 'Doe', email: 'ada@example.com')
      other_store = spree_stores(:other)

      expect(Spree.customer_class.new(
               password: 'secret123',
               first_name: 'Jane',
               last_name: 'Doe',
               email: 'ADA@example.com',
               store: other_store
             )).to be_valid
      expect(Spree.customer_class.new(
               password: 'secret123',
               first_name: 'Jane',
               last_name: 'Doe',
               email: 'ADA@example.com'
             )).not_to be_valid
    end

    it 'rejects a malformed email' do
      record = Spree.customer_class.new(password: 'secret123', first_name: 'Jane', last_name: 'Doe', email: 'not-an-email')

      expect(record).not_to be_valid
      expect(record.errors.of_kind?(:email, :invalid)).to be(true)
    end

    it 'rejects an email longer than 254 characters' do
      record = Spree.customer_class.new(
        password: 'secret123',
        first_name: 'Jane',
        last_name: 'Doe',
        email: "#{'a' * 245}@example.com"
      )

      expect(record).not_to be_valid
      expect(record.errors.of_kind?(:email, :too_long)).to be(true)
    end

    it 'keeps an existing malformed email saveable when the email does not change' do
      record = spree_customers(:jane)
      record.update_column(:email, 'legacy-invalid')

      expect(record.reload.update(first_name: 'Updated')).to be(true)
    end
  end

  describe 'password reset tokens' do
    it 'round-trips through find_by_password_reset_token' do
      token = customer.generate_token_for(:password_reset)
      expect(described_class.find_by_password_reset_token(token)).to eq(customer)
    end

    it 'invalidates the token when the password changes' do
      token = customer.generate_token_for(:password_reset)
      customer.update!(password: 'new-secret-123', password_confirmation: 'new-secret-123')
      expect(described_class.find_by_password_reset_token(token)).to be_nil
    end
  end

  it_behaves_like 'account lockout' do
    let(:lockable) { customer }
  end

  describe '#addresses' do
    let(:customer) { spree_customers(:jane) }

    # Equal sort keys come back from PostgreSQL in either order.
    it 'lists addresses saved in the same instant in creation order' do
      addresses = spree_addresses(:home, :office).each { |address| address.update!(owner: customer) }
      saved_at = Time.current
      addresses.reverse_each { |address| address.update_column(:updated_at, saved_at) }

      expect(customer.addresses.to_a).to eq(addresses)
    end
  end

  describe 'use_billing' do
    let(:customer) { spree_customers(:jane) }
    let(:address) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '1 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: customer
      )
    end

    # One entry serving both slots. The old copy left the customer's default
    # shipping address as a row their own address book could not see.
    it 'points the shipping slot at the billing entry' do
      customer.bill_address = address
      customer.use_billing = true
      customer.save!

      expect(customer.reload.ship_address_id).to eq(address.id)
      expect(customer.addresses.map(&:id)).to eq([address.id])
    end

    # Overwriting the existing shipping entry in place copied the billing
    # entry's label onto it, and two entries in one book cannot share a label.
    it 'replaces an existing shipping address rather than overwriting it' do
      labelled = Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '2 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: customer,
        label: 'Home'
      )
      customer.update!(bill_address: labelled, ship_address: Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '3 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: customer,
        label: 'Office'
      ))
      customer.use_billing = true

      expect(customer.save).to be(true)
      expect(customer.reload.ship_address_id).to eq(labelled.id)
    end
  end
end
