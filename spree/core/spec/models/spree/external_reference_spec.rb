require 'spec_helper'

RSpec.describe Spree::ExternalReference, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:product) { spree_products(:shirt) }

  describe 'validation' do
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
end
