require 'spec_helper'

RSpec.describe Spree::SingleStoreResource do
  let(:store) { @default_store }
  let(:other_store) { create(:store) }

  describe "a record's customer" do
    it "refuses another store's customer" do
      credit = build(:store_credit, store: store, customer: create(:customer, store: other_store))

      expect(credit).not_to be_valid
      expect(credit.errors.of_kind?(:customer, :invalid)).to be(true)
    end

    it "accepts the store's own customer" do
      expect(build(:store_credit, store: store, customer: create(:customer, store: store))).to be_valid
    end

    it 'accepts a customer the upgrade step has not given a store yet' do
      customer = create(:customer)
      customer.update_column(:store_id, nil)

      expect(build(:store_credit, store: store, customer: customer.reload)).to be_valid
    end
  end

  it "refuses a company membership for another store's customer" do
    membership = build(:company_membership, company: create(:company, store: store), customer: create(:customer, store: other_store))

    expect(membership).not_to be_valid
  end
end
