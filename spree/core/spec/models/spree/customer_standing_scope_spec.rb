require 'spec_helper'

RSpec.describe 'Spree.customer_class.with_standing_for_company' do
  use_record_fixtures

  let(:store) { @default_store }
  let!(:parent) { Spree::Company.create!(store: store, name: 'Acme Corp') }
  let!(:child) { Spree::Company.create!(store: store, name: 'EMEA Division', parent: parent, kind: 'division') }

  let!(:group_buyer) { spree_customers(:jane) }
  let!(:division_buyer) { spree_customers(:sam) }
  let!(:outsider) { spree_customers(:ana) }

  before do
    Spree::Current.store = store
    Spree::CompanyMembership.create!(company: parent, customer: group_buyer)
    Spree::CompanyMembership.create!(company: child, customer: division_buyer)
  end

  after { Spree::Current.reset }

  subject(:matches) { Spree.customer_class.with_standing_for_company(child) }

  # Standing covers a node and everything below it, so a member of the parent
  # may buy for the child. Filtering on the membership row alone would hide
  # the group-level buyer.
  it 'includes members of the node and of its ancestors' do
    expect(matches).to include(division_buyer, group_buyer)
    expect(matches).not_to include(outsider)
  end

  it 'excludes a subsidiary-only member when asked about the parent' do
    parent_matches = Spree.customer_class.with_standing_for_company(parent)

    expect(parent_matches).to include(group_buyer)
    expect(parent_matches).not_to include(division_buyer)
  end

  it 'accepts a prefixed id, as a Ransack scope receives it' do
    expect(Spree.customer_class.with_standing_for_company(child.prefixed_id)).to include(group_buyer)
  end

  # The dashboard's resource filter is multi-select, so the scope arrives with
  # a list rather than a single id.
  it 'accepts a list of ids and matches standing over any of them' do
    other_root = Spree::Company.create!(store: store, name: 'Globex')
    globex_buyer = spree_customers(:lee)
    Spree::CompanyMembership.create!(company: other_root, customer: globex_buyer)

    matches = Spree.customer_class.with_standing_for_company([child.prefixed_id, other_root.prefixed_id])

    expect(matches).to include(division_buyer, group_buyer, globex_buyer)
    expect(matches).not_to include(outsider)
    # Ransack passes each value of a list filter as its own argument.
    expect(Spree.customer_class.with_standing_for_company(child.prefixed_id, other_root.prefixed_id)).to match_array(matches)
  end

  it 'returns nothing for a blank or unknown company' do
    expect(Spree.customer_class.with_standing_for_company(nil)).to be_empty
    expect(Spree.customer_class.with_standing_for_company('comp_nonexistent')).to be_empty
  end

  # The value arrives off a query string, so reading it through the global
  # constant would let one tenant filter by another's node.
  it 'refuses a company id belonging to another store' do
    other = Spree::Company.create!(store: spree_stores(:other), name: 'Other Tenant')
    Spree::CompanyMembership.new(
      company: other,
      customer: outsider,
      role: other.buyer_role
    ).tap { |legacy| legacy.save!(validate: false) }

    expect(Spree.customer_class.with_standing_for_company(other.prefixed_id)).to be_empty
  end

  it 'returns each customer once even with several qualifying memberships' do
    Spree::CompanyMembership.create!(company: child, customer: group_buyer)

    expect(matches.to_a.count(group_buyer)).to eq(1)
  end
end
