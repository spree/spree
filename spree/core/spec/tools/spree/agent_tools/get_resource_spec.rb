require 'spec_helper'

# The record fetch itself goes through the Admin API and is covered in
# spree/api. This checks how the names an agent sends in `expand` are read.
RSpec.describe Spree::AgentTools::GetResource do
  use_record_fixtures

  subject(:tool) { described_class.new(context) }

  let(:context) { Spree::AgentTools::Context.new(store: @default_store, user: spree_admin_users(:admin)) }
  let(:entry) { instance_double(Spree::AgentTools::ResourceMap::Entry, key: 'orders', expandable_associations: %w[items payments]) }

  def expansions(expand)
    tool.expansions(entry, expand)
  end

  it 'asks for nothing when no names are given' do
    expect(expansions(nil)).to eq([[], nil])
  end

  it 'accepts a dotted name by the association it starts with' do
    expect(expansions(['items.variant'])).to eq([['items.variant'], nil])
  end

  it 'reads a comma-separated string' do
    expect(expansions(['items, payments'])).to eq([%w[items payments], nil])
  end

  it 'reads a list JSON-encoded into one string' do
    expect(expansions(['["items", "Payments"]'])).to eq([%w[items payments], nil])
  end

  it 'reads a bracketed list that is not valid JSON' do
    expect(expansions('[items, payments]')).to eq([%w[items payments], nil])
  end

  it 'refuses what is left of a bracketed string that is not a list of names' do
    _, refusal = expansions(['[1]x'])

    expect(refusal[:error]).to include('1]x')
  end

  it 'refuses a name the resource does not offer and lists the ones it does' do
    requested, refusal = expansions(['line_items.variant'])

    expect(requested).to be_nil
    expect(refusal).to eq(error: 'orders cannot expand line_items.variant.', expandable: %w[items payments])
  end
end
