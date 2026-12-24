require 'spec_helper'

RSpec.describe Spree::ExternalReference, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:product) { spree_products(:shirt) }

  describe 'normalization' do
    it 'downcases and strips the system key' do
      reference = Spree::ExternalReference.create!(external_id: 'EXT-1', resource: product, store: store, system: '  ERP  ')

      expect(reference.system).to eq('erp')
    end

    it 'strips the external id' do
      reference = Spree::ExternalReference.create!(system: 'erp', resource: product, store: store, external_id: '  MAT-100 ')

      expect(reference.external_id).to eq('MAT-100')
    end
  end

  describe 'validation' do
    it 'rejects a system key that is not a plain lowercase token' do
      reference = Spree::ExternalReference.new(external_id: 'EXT-3', resource: product, store: store, system: 'my system!')

      expect(reference).not_to be_valid
      expect(reference.errors[:system]).to be_present
    end

    it 'allows one reference per system for the same record' do
      Spree::ExternalReference.create!(resource: product, store: store, system: 'erp', external_id: 'MAT-100')
      pim = Spree::ExternalReference.new(resource: product, store: store, system: 'pim', external_id: 'SKU-1')

      expect(pim).to be_valid
    end

    it 'rejects a second reference for the same record and system' do
      Spree::ExternalReference.create!(resource: product, store: store, system: 'erp', external_id: 'MAT-100')
      duplicate = Spree::ExternalReference.new(resource: product, store: store, system: 'erp', external_id: 'MAT-200')

      expect(duplicate).not_to be_valid
      expect(duplicate.errors[:resource_id]).to be_present
    end

    it 'rejects the same external id pointing at two records in one system' do
      Spree::ExternalReference.create!(resource: product, store: store, system: 'erp', external_id: 'MAT-100')
      other = Spree::ExternalReference.new(resource: spree_products(:cap), store: store, system: 'erp', external_id: 'MAT-100')

      expect(other).not_to be_valid
      expect(other.errors[:external_id]).to be_present
    end

    it 'allows the same external id in two different systems' do
      Spree::ExternalReference.create!(resource: product, store: store, system: 'erp', external_id: 'MAT-100')
      pim = Spree::ExternalReference.new(resource: spree_products(:cap), store: store, system: 'pim', external_id: 'MAT-100')

      expect(pim).to be_valid
    end

    it 'allows the same external id in another store' do
      other_store = spree_stores(:other)
      Spree::ExternalReference.create!(resource: product, store: store, system: 'erp', external_id: 'MAT-100')
      elsewhere = Spree::ExternalReference.new(
        resource: Spree::Product.create!(name: 'Product 1', sku: 'PRODUCT-1', status: 'active', prices: [{ currency: 'USD', amount: 19.99 }],
                                         store: other_store),
        store: other_store,
        system: 'erp',
        external_id: 'MAT-100'
      )

      expect(elsewhere).to be_valid
    end

    # How the system an id belongs to gets a say, such as a tax service
    # checking a company code against the merchant's account.
    context 'with a registered validator' do
      let(:validator) do
        Class.new(ActiveModel::Validator) do
          def validate(reference)
            reference.errors.add(:base, 'Unknown to the ERP') if reference.system == 'erp' && reference.external_id == 'MISSING'
          end
        end
      end

      around do |example|
        Spree.validators.external_references.register(validator)
        example.run
      ensure
        Spree.validators.external_references.unregister(validator)
      end

      it 'refuses an id the validator rejects' do
        reference = Spree::ExternalReference.new(resource: product, store: store, system: 'erp', external_id: 'MISSING')

        expect(reference).not_to be_valid
        expect(reference.errors.full_messages).to eq(['Unknown to the ERP'])
      end

      it 'keeps an id the validator accepts' do
        expect(Spree::ExternalReference.new(resource: product, store: store, system: 'erp', external_id: 'MAT-100')).to be_valid
      end
    end
  end

  describe 'database constraints' do
    it 'refuses a duplicate (store, system, resource) at the database level' do
      Spree::ExternalReference.create!(resource: product, store: store, system: 'erp', external_id: 'MAT-100')
      duplicate = Spree::ExternalReference.new(resource: product, store: store, system: 'erp', external_id: 'MAT-200')

      expect { duplicate.save(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
    end

    it 'refuses a duplicate (store, system, external_id) at the database level' do
      Spree::ExternalReference.create!(resource: product, store: store, system: 'erp', external_id: 'MAT-100')
      duplicate = Spree::ExternalReference.new(
        resource: spree_products(:cap),
        store: store,
        system: 'erp',
        external_id: 'MAT-100'
      )

      expect { duplicate.save(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
    end
  end
end
