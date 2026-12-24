require 'spec_helper'

RSpec.describe Spree::SingleStoreResource do
  use_record_fixtures

  let(:store) { @default_store }
  let(:other_store) { spree_stores(:other) }

  describe "a record's customer" do
    it "refuses another store's customer" do
      credit = Spree::StoreCredit.new(
        amount: 150,
        currency: 'USD',
        created_by: spree_admin_users(:admin),
        store: store,
        customer: Spree.customer_class.create!(email: 'customer1@example.com', password: 'secret123', first_name: 'Jane', last_name: 'Doe',
                                               store: other_store)
      )

      expect(credit).not_to be_valid
      expect(credit.errors.of_kind?(:customer, :invalid)).to be(true)
    end

    it "accepts the store's own customer" do
      expect(Spree::StoreCredit.new(
               amount: 150,
               currency: 'USD',
               created_by: spree_admin_users(:admin),
               store: store,
               customer: spree_customers(:jane)
             )).to be_valid
    end

    it 'accepts a customer the upgrade step has not given a store yet' do
      customer = spree_customers(:jane)
      customer.update_column(:store_id, nil)

      expect(Spree::StoreCredit.new(
               amount: 150,
               currency: 'USD',
               created_by: spree_admin_users(:admin),
               store: store,
               customer: customer.reload
             )).to be_valid
    end
  end

  it "refuses a company membership for another store's customer" do
    membership = Spree::CompanyMembership.new(
      company: Spree::Company.create!(name: 'Acme Corp 1', store: store),
      customer: Spree.customer_class.create!(email: 'customer2@example.com', password: 'secret123', first_name: 'Jane', last_name: 'Doe',
                                             store: other_store)
    )

    expect(membership).not_to be_valid
  end
end
