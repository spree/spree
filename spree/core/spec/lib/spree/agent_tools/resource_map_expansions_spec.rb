require 'spec_helper'

# Serializers declared here so the source scan has a file to read: the map
# finds a serializer's file through the autoloader, or else through where
# the constant was defined, which is this file.
module ResourceMapExpansionsSpec
  class PartSerializer
    include Alba::Resource

    attributes :id
  end

  class WidgetSerializer
    include Alba::Resource

    attributes :name
    many :parts, resource: proc { PartSerializer }, if: proc { expand?('parts') }
    one :maker, resource: 'ResourceMapExpansionsSpec::PartSerializer', if: proc { expand?('maker') }
    one :owner, resource: proc { |record| record.serializer }
  end
end

RSpec.describe Spree::AgentTools::ResourceMap do
  let(:widget) { ResourceMapExpansionsSpec::WidgetSerializer }
  let(:part) { ResourceMapExpansionsSpec::PartSerializer }

  describe '.expandable_associations_of' do
    it "reads the names a serializer's source passes to expand?" do
      expect(described_class.expandable_associations_of(widget)).to include('parts', 'maker')
    end

    it 'offers nothing without a serializer' do
      expect(described_class.expandable_associations_of(nil)).to eq([])
    end
  end

  describe '.association_names_of' do
    it 'lists every association, conditional or not, and no plain attribute' do
      expect(described_class.association_names_of(widget)).to contain_exactly('parts', 'maker', 'owner')
    end

    it 'lists nothing without a serializer' do
      expect(described_class.association_names_of(nil)).to eq([])
    end
  end

  describe '.nested_serializer' do
    it 'reads the serializer an association is written with' do
      expect(described_class.nested_serializer(widget, 'parts')).to eq(part)
    end

    it 'resolves a serializer named by a string' do
      expect(described_class.nested_serializer(widget, 'maker')).to eq(part)
    end

    it 'cannot tell a serializer chosen per record' do
      expect(described_class.nested_serializer(widget, 'owner')).to be_nil
    end

    it 'answers nil for a plain attribute or an unknown name' do
      expect(described_class.nested_serializer(widget, 'name')).to be_nil
      expect(described_class.nested_serializer(widget, 'nonexistent')).to be_nil
    end
  end
end
