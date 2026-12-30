require 'spec_helper'
require Spree::Api::Engine.root.join('lib/spree/api/enum_types').to_s

RSpec.describe Spree::Api::EnumTypes do
  def property(enum_type_name, enum)
    Typelizer::Property.new(name: :status, type: :string, enum: enum, enum_type_name: enum_type_name)
  end

  let(:monorepo_root) { Spree::Api::Engine.root.join('../..') }

  it 'matches the committed JSON (run `bundle exec rake typelizer:generate` to refresh it)' do
    Rails.autoloaders.main.eager_load_dir(Spree::Api::Engine.root.join('app/serializers/spree/api/v3').to_s)

    expect(monorepo_root.join(described_class::PATH).read).to eq(described_class.new.render)
  end

  it 'reads the serializers while another spec\'s unnamed serializer class is still alive' do
    unnamed = Class.new(Spree::Api::V3::ProductSerializer)

    expect(described_class.serializer_properties).to be_present
    expect(unnamed.name).to be_nil
  end

  it 'exports each named list once, leaving out the code lists' do
    data = described_class.new([
      property('ProductStatus', %w[draft active]),
      property('ProductStatus', %w[draft active]),
      property('SellerOptionAdditions', %w[none values]),
      property('CurrencyCode', %w[EUR USD]),
      property(nil, %w[a b])
    ]).data

    expect(data).to eq([
      { name: 'ProductStatus', constant: 'PRODUCT_STATUSES', closed: false, values: %w[draft active] },
      { name: 'SellerOptionAdditions', constant: 'SELLER_OPTION_ADDITIONS', closed: true, values: %w[none values] }
    ])
  end

  it 'finds two attributes of one serializer that disagree, which Typelizer would collapse into one' do
    nested = property('ProductStatus', %w[draft])
    parent = Typelizer::Property.new(name: :product, type: Typelizer::Shape.new(properties: [nested]))

    expect(described_class.named_properties([property('ProductStatus', %w[draft active]), parent]).size).to eq(2)
  end

  it 'refuses a list two serializers declare with different values' do
    generator = described_class.new([property('ProductStatus', %w[draft active]), property('ProductStatus', %w[draft])])

    expect { generator.data }.to raise_error(described_class::ConflictError, /ProductStatus/)
  end
end
