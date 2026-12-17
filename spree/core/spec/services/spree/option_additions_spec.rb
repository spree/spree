require 'spec_helper'

RSpec.describe Spree::OptionAdditions, type: :service do
  subject(:additions) { described_class.new(store: store, seller: seller) }

  let(:store) { Spree::Store.default }
  let(:seller) { create(:seller, :approved, store: store) }
  let!(:size) { create(:option_type, store: store, name: 'size', label: 'Size') }

  describe '#level' do
    it 'lets staff add anything' do
      expect(described_class.new(store: store).level).to eq('types_and_values')
    end

    it "follows the store's setting for an approved seller" do
      allow_any_instance_of(Spree::Store).to receive(:preferred_seller_option_additions).and_return('values')

      expect(additions.level).to eq('values')
    end

    it 'lets a seller who is not approved add nothing' do
      allow_any_instance_of(Spree::Store).to receive(:preferred_seller_option_additions).and_return('types_and_values')

      expect(described_class.new(store: store, seller: create(:seller, store: store)).level).to eq('none')
    end
  end

  describe '#refusals' do
    it 'refuses everything unknown for a deleted seller, whatever the setting' do
      allow_any_instance_of(Spree::Store).to receive(:preferred_seller_option_additions).and_return('types_and_values')
      seller.update_column(:deleted_at, Time.current)

      expect(additions.refusals([%w[Size Small]]).pluck(:code)).to eq([:unknown_option_value])
    end

    it 'refuses everything unknown by default' do
      expect(additions.refusals([%w[Size Small], %w[Material Wool]]).pluck(:code)).
        to contain_exactly(:unknown_option_value, :unknown_option_type)
    end

    it 'refuses a new type but not a new value at the values level' do
      allow_any_instance_of(Spree::Store).to receive(:preferred_seller_option_additions).and_return('values')

      expect(additions.refusals([%w[Size Small], %w[Material Wool]]).pluck(:code)).to eq([:unknown_option_type])
    end

    it 'asks for a Latin name, which a label alone cannot give' do
      allow_any_instance_of(Spree::Store).to receive(:preferred_seller_option_additions).and_return('values')

      expect(additions.refusals([%w[Size 大]])).to eq([{ code: :option_name_required, options: { label: '大' } }])
    end

    it "refuses a type name longer than the column's limit" do
      allow_any_instance_of(Spree::Store).to receive(:preferred_seller_option_additions).and_return('types_and_values')

      expect(additions.refusals([['M' * 101, 'Wool']]).pluck(:code)).to eq([:option_name_too_long])
    end
  end

  describe '#add!' do
    before { allow_any_instance_of(Spree::Store).to receive(:preferred_seller_option_additions).and_return('types_and_values') }

    it "adds what is missing for the seller, the type out of the storefront's filters" do
      values = additions.add!([%w[Material Wool], %w[Size Small]])

      material = Spree::OptionType.find_by!(store: store, name: 'material')
      expect(material).to have_attributes(label: 'Material', filterable: false, created_by: seller)
      expect(values.map(&:name)).to eq(%w[wool small])
      expect(values).to all(have_attributes(created_by: seller))
    end

    it 'returns an existing value unchanged' do
      small = create(:option_value, option_type: size, name: 'small', label: 'Small')

      expect { additions.add!([%w[size SMALL]]) }.not_to change(Spree::OptionValue, :count)
      expect(small.reload.label).to eq('Small')
    end

    it 'touches no product that uses the type' do
      product = create(:product, store: store)
      product.option_types << size
      product.update_column(:updated_at, 1.day.ago)

      expect { additions.add!([%w[Size Small]]) }.not_to(change { product.reload.updated_at })
    end

    it 'creates staff options filterable, recorded against whoever made the request' do
      staff = create(:admin_user)
      Spree::Current.actor = staff

      described_class.new(store: store).add!([%w[Material Wool]])

      material = Spree::OptionType.find_by!(name: 'material')
      expect(material).to have_attributes(filterable: true, created_by: staff)
      expect(material.option_values.sole.created_by).to eq(staff)
    end
  end

  # Inside a caller's transaction on PostgreSQL, a failed insert aborts every
  # later statement unless it ran in a savepoint.
  describe 'a name another write has just taken' do
    let!(:taken) { create(:option_value, option_type: size, name: 'navy', label: 'Navy') }

    let(:inserts) { [] }

    before do
      # The first lookup misses, as when the other write commits just after it.
      missed = false
      allow(Spree::OptionValue).to receive(:with_name).and_wrap_original do |original, *arguments|
        next original.call(*arguments) if missed

        missed = true
        Spree::OptionValue.none
      end
      allow_any_instance_of(Spree::OptionValue).to receive(:valid?).and_wrap_original do |original, *arguments|
        original.call(*arguments)
        original.receiver.errors.clear
        true
      end
      allow_any_instance_of(Spree::OptionValue).to(receive(:save!).and_wrap_original do |original|
        inserts << original.receiver
        original.call(validate: false)
      end)
    end

    it 'returns the record the other write created and keeps the transaction usable' do
      ActiveRecord::Base.transaction do
        value, created = described_class.new(store: store).add_option_value(size, label: 'Navy')

        expect(inserts.size).to eq(1)
        expect([value, created]).to eq([taken, false])
        expect(Spree::OptionValue.where(option_type: size).count).to eq(1)
      end
    end
  end

  describe '#add_option_type' do
    context 'when the store lets sellers add types' do
      before { allow_any_instance_of(Spree::Store).to receive(:preferred_seller_option_additions).and_return('types_and_values') }

      it 'asks for a Latin name when the label has none' do
        expect { additions.add_option_type(label: '素材') }.
          to raise_error(ActiveRecord::RecordInvalid, /needed in Latin letters/)
      end

      it 'takes a Latin name beside the label' do
        type, created = additions.add_option_type(label: '素材', name: 'material')

        expect(created).to be(true)
        expect(type).to have_attributes(name: 'material', label: '素材')
      end
    end

    it 'refuses a new type when the store manages them, and still finds an existing one' do
      expect { additions.add_option_type(label: 'Material') }.
        to raise_error(ActiveRecord::RecordInvalid, /manages its option types/)
      expect(additions.add_option_type(label: 'size')).to eq([size, false])
    end
  end
end
