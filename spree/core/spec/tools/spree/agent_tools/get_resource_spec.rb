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
    allow(Spree::AgentTools::ResourceMap).to receive(:association_names_of).and_return([])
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
    expect(expansions(nil)).to eq([[], []])
  end

  it 'accepts a dotted name by the association it starts with' do
    expect(expansions(['items.variant'])).to eq([['items.variant'], []])
  end

  it 'reads a comma-separated string' do
    expect(expansions(['items, payments'])).to eq([%w[items payments], []])
  end

  it 'reads a list JSON-encoded into one string' do
    expect(expansions(['["items", "Payments"]'])).to eq([%w[items payments], []])
  end

  it 'reads a bracketed list that is not valid JSON' do
    expect(expansions('[items, payments]')).to eq([%w[items payments], []])
  end

  it 'names what is left of a bracketed string that is not a list of names' do
    _, not_expanded = expansions(['[1]x'])

    expect(not_expanded).to eq(['1]x'])
  end

  it 'names a dotted name whose later segment the association does not offer' do
    _, not_expanded = expansions(['items.nonexistent'])

    expect(not_expanded).to eq(['items.nonexistent (items offers option_values, tax_lines, and variant)'])
  end

  it 'passes through an association the item always includes' do
    expect(expansions(['items.option_values'])).to eq([['items.option_values'], []])
  end

  it 'still checks a child below an association the item always includes' do
    expect(expansions(['items.option_values.option_type'])).to eq([['items.option_values.option_type'], []])

    _, not_expanded = expansions(['items.option_values.nonexistent'])
    expect(not_expanded).to eq(['items.option_values.nonexistent (items.option_values offers option_type)'])
  end

  it 'names a dotted name with an empty segment' do
    _, not_expanded = expansions(['items..variant'])

    expect(not_expanded).to eq(['items..variant (an empty segment)'])
  end

  it 'leaves the rest to the API past an association whose serializer it cannot tell' do
    expect(expansions(['payments.anything'])).to eq([['payments.anything'], []])
  end

  it 'keeps the names it can expand and sets aside the ones it cannot' do
    expect(expansions(%w[items line_items.variant])).to eq([%w[items], %w[line_items.variant]])
  end

  it 'accepts an association the record always includes' do
    allow(Spree::AgentTools::ResourceMap).to receive(:association_names_of).with(entry.serializer_class).and_return(%w[market])

    expect(expansions(%w[market])).to eq([%w[market], []])
  end

  describe 'reading what came back' do
    def absent(attributes, requested)
      tool.send(:absent_expansions, attributes, requested)
    end

    it 'names a requested path the record does not hold' do
      record = { 'items' => [{ 'variant' => { 'id' => 'variant_1' } }] }

      expect(absent(record, %w[items.variant products items.option_values])).
        to eq(['products (not on this record)', 'items.option_values (not on this record)'])
    end

    it 'counts an empty list or a nil along the path as present' do
      expect(absent({ 'items' => [], 'customer' => nil }, %w[items.variant customer.addresses])).to eq([])
    end

    it 'reads keys written as symbols' do
      expect(absent({ items: [{ variant: {} }] }, %w[items.variant])).to eq([])
    end
  end

  describe 'the note on a partial fetch' do
    it 'adds nothing when every name was expanded' do
      expect(tool.send(:not_expanded_note, entry, [])).to eq({})
    end

    it 'names what was left out and what can be expanded' do
      note = tool.send(:not_expanded_note, entry, ['line_items'])

      expect(note[:not_expanded]).to start_with('orders cannot expand line_items.')
      expect(note[:expandable]).to eq(%w[items payments])
    end
  end
end
