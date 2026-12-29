require 'spec_helper'

# The record fetch itself goes through the Admin API and is covered in
# spree/api. This checks how the names an agent sends in `expand` are read.
RSpec.describe Spree::AgentTools::GetResource do
  use_record_fixtures

  subject(:tool) { described_class.new(context) }

  let(:context) { Spree::AgentTools::Context.new(store: @default_store, user: spree_admin_users(:admin)) }
  let(:item_serializer) { Class.new }
  let(:option_value_serializer) { Class.new }
  let(:entry) do
    instance_double(Spree::AgentTools::ResourceMap::Entry, key: 'orders', serializer_class: Class.new,
                                                           expandable_associations: %w[items payments])
  end

  before do
    allow(Spree::AgentTools::ResourceMap).to receive(:nested_serializer).and_return(nil)
    allow(Spree::AgentTools::ResourceMap).to receive(:nested_serializer).with(entry.serializer_class, 'items').and_return(item_serializer)
    allow(Spree::AgentTools::ResourceMap).to receive(:expandable_associations_of).with(item_serializer).and_return(%w[variant tax_lines])
    allow(Spree::AgentTools::ResourceMap).to receive(:association_names_of).with(item_serializer).and_return(%w[option_values variant])
    allow(Spree::AgentTools::ResourceMap).to receive(:nested_serializer).with(item_serializer, 'option_values').and_return(option_value_serializer)
    allow(Spree::AgentTools::ResourceMap).to receive(:expandable_associations_of).with(option_value_serializer).and_return(%w[option_type])
    allow(Spree::AgentTools::ResourceMap).to receive(:association_names_of).with(option_value_serializer).and_return([])
  end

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

  it 'refuses a dotted name whose later segment the association does not offer' do
    _, refusal = expansions(['items.nonexistent'])

    expect(refusal[:error]).to eq('orders cannot expand items.nonexistent (items offers option_values, tax_lines, and variant).')
  end

  it 'passes through an association the item always includes' do
    expect(expansions(['items.option_values'])).to eq([['items.option_values'], nil])
  end

  it 'still checks a child below an association the item always includes' do
    expect(expansions(['items.option_values.option_type'])).to eq([['items.option_values.option_type'], nil])

    _, refusal = expansions(['items.option_values.nonexistent'])
    expect(refusal[:error]).to eq('orders cannot expand items.option_values.nonexistent (items.option_values offers option_type).')
  end

  it 'refuses a dotted name with an empty segment' do
    _, refusal = expansions(['items..variant'])

    expect(refusal[:error]).to include('items..variant (an empty segment)')
  end

  it 'leaves the rest to the API past an association whose serializer it cannot tell' do
    expect(expansions(['payments.anything'])).to eq([['payments.anything'], nil])
  end

  it 'refuses a name the resource does not offer and lists the ones it does' do
    requested, refusal = expansions(['line_items.variant'])

    expect(requested).to be_nil
    expect(refusal).to eq(error: 'orders cannot expand line_items.variant.', expandable: %w[items payments])
  end
end
