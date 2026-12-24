require 'spec_helper'

# Owners name their default slots differently — a customer keeps
# bill_address_id, a company node default_bill_address_id — so the flags are
# exercised against both to prove the concern, not one owner's columns.
RSpec.describe Spree::HasAddressBook do
  use_record_fixtures

  let(:store) { @default_store }

  shared_examples 'an address book owner' do
    it 'promotes the address to both slots' do
      owner.assign_default_address(address_id: address.id)

      expect(owner.default_address_id(:bill)).to eq(address.id)
      expect(owner.default_address_id(:ship)).to eq(address.id)
    end

    it 'promotes only the slot asked for' do
      owner.assign_default_address(address_id: address.id, billing: true, shipping: false)

      expect(owner.default_address_id(:bill)).to eq(address.id)
      expect(owner.default_address_id(:ship)).to be_nil
    end

    it 'gives up a slot this address holds' do
      owner.assign_default_address(address_id: address.id)
      owner.assign_default_address(address_id: address.id, billing: false, shipping: false)

      expect(owner.default_address_id(:bill)).to be_nil
      expect(owner.default_address_id(:ship)).to be_nil
    end

    # Another entry's default is not this caller's business.
    it 'leaves a slot another address holds' do
      owner.assign_default_address(address_id: other_address.id)
      owner.assign_default_address(address_id: address.id, billing: false, shipping: false)

      expect(owner.default_address_id(:bill)).to eq(other_address.id)
    end

    # The release is a conditional update, not a read-then-write: a promotion
    # that lands between the two must survive. Simulated by moving the slot
    # behind this instance's back, which is exactly what the other request
    # would have done.
    it 'does not undo a promotion that landed after it read the slot' do
      owner.assign_default_address(address_id: address.id)
      owner.default_address_id(:bill) # the stale read this request would hold

      owner.class.where(id: owner.id).
        update_all(owner.default_address_columns[:bill] => other_address.id)

      owner.assign_default_address(address_id: address.id, billing: false, shipping: nil)

      expect(owner.reload.default_address_id(:bill)).to eq(other_address.id)
    end

    it 'leaves a slot alone when the flag is nil' do
      owner.assign_default_address(address_id: other_address.id)
      owner.assign_default_address(address_id: address.id, billing: nil, shipping: nil)

      expect(owner.default_address_id(:bill)).to eq(other_address.id)
    end
  end

  context 'a customer' do
    let(:owner) { spree_customers(:jane) }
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
        owner: owner
      )
    end
    let(:other_address) do
      Spree::Address.create!(
        first_name: 'John',
        last_name: 'Doe',
        address1: '2 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        owner: owner
      )
    end

    it_behaves_like 'an address book owner'
  end

  context 'a company node' do
    let(:owner) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }
    let(:address) do
      Spree::Address.create!(
        address1: '3 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        label: 'Site 3',
        owner: owner
      )
    end
    let(:other_address) do
      Spree::Address.create!(
        address1: '4 Lovely Street',
        city: 'New York',
        country_code: 'US',
        state_code: 'NY',
        postal_code: '10118',
        company: 'Company',
        phone: '555-555-0199',
        label: 'Site 4',
        owner: owner
      )
    end

    it_behaves_like 'an address book owner'
  end
end
