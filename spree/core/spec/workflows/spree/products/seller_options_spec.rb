require 'spec_helper'

# A seller's product save adds the options it names under the store's rule,
# and a refused save leaves no new options behind
# (docs/plans/6.2-seller-permissions.md).
RSpec.describe 'Seller-added options on a product save', type: :model do
  use_record_fixtures

  let(:store) { Spree::Store.default }
  let(:seller) { spree_sellers(:northwind) }
  let!(:colour) { Spree::OptionType.create!(store: store, name: 'colour', label: 'Colour') }

  def create_product(name:, options:, seller: self.seller)
    Spree.product_create_workflow.call(
      store: store, seller: seller,
      record: store.products.new(seller: seller),
      attributes: { name: name, variants: [{ sku: "SKU-#{SecureRandom.hex(3)}", options: options }] }
    )
  end

  it 'refuses a value the marketplace lacks by default, on variants' do
    result = create_product(name: 'Shawl', options: [{ name: 'colour', value: 'Navy blue' }])

    expect(result).to be_failure
    expect(result.value.errors.details[:variants].pluck(:error)).to eq([:unknown_option_value])
    expect(colour.option_values).to be_empty
  end

  context 'when sellers may add types and values' do
    before { allow_any_instance_of(Spree::Store).to receive(:preferred_seller_option_additions).and_return('types_and_values') }

    it 'adds the options, recording the seller, before the variant uses them' do
      result = create_product(name: 'Shawl', options: [{ name: 'Material', value: 'Wool' }, { name: 'colour', value: 'Navy blue' }])

      expect(result).to be_success
      navy = colour.option_values.find_by!(name: 'navy-blue')
      material = Spree::OptionType.find_by!(name: 'material')
      expect(navy.added_by_seller).to eq(seller)
      expect(material).to have_attributes(filterable: false, added_by_seller: seller)
      expect(result.value.variants.first.option_values).to contain_exactly(navy, material.option_values.sole)
    end

    it 'leaves no new options behind when the product is refused' do
      expect {
        result = create_product(name: '', options: [{ name: 'Material', value: 'Wool' }, { name: 'colour', value: 'Navy blue' }])
        expect(result).to be_failure
      }.not_to change { [Spree::OptionType.count, Spree::OptionValue.count] }
    end

    it 'refuses a save that would add more new options than one save may' do
      stub_const('Spree::OptionAdditions::MAX_ADDED', 2)

      expect {
        result = create_product(name: 'Shawl', options: [{ name: 'colour', value: 'Red' }, { name: 'Size', value: 'Small' },
                                                         { name: 'Material', value: 'Wool' }])
        expect(result).to be_failure
        expect(result.value.errors.details[:variants].pluck(:error)).to eq([:too_many_new_options])
      }.not_to change { [Spree::OptionType.count, Spree::OptionValue.count] }
    end

    it 'leaves no new options behind when a refused save runs inside a caller\'s transaction' do
      expect {
        ActiveRecord::Base.transaction(requires_new: true) do
          expect(create_product(name: '', options: [{ name: 'Material', value: 'Wool' }])).to be_failure
        end
      }.not_to change { [Spree::OptionType.count, Spree::OptionValue.count] }
    end

    it 'leaves no new options behind when the update is refused' do
      product = spree_products(:shirt).tap { |product| product.update!(seller: seller) }

      expect {
        result = Spree.product_update_workflow.call(product: product, seller: seller,
                                                    attributes: { name: '', variants: [{ options: [{ name: 'colour', value: 'Navy blue' }] }] })
        expect(result).to be_failure
      }.not_to change(Spree::OptionValue, :count)
    end

    it 'leaves staff saves unrestricted and unattributed' do
      allow_any_instance_of(Spree::Store).to receive(:preferred_seller_option_additions).and_return('none')

      result = create_product(name: 'Shawl', options: [{ name: 'colour', value: 'Red' }], seller: nil)

      expect(result).to be_success
      expect(colour.option_values.find_by!(name: 'red').added_by_seller_id).to be_nil
    end
  end
end
