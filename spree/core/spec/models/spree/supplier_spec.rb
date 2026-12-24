require 'spec_helper'

module Spree
  describe Supplier, type: :model do
    use_record_fixtures

    let(:store) { Spree::Store.default }

    let(:new_record) { Spree::Supplier.new(name: 'Paper Mill') }

    it_behaves_like 'metadata'
    it_behaves_like 'lifecycle events'

    describe 'validations' do
      it 'requires a name unique within the store' do
        Spree::Supplier.create!(
          contact_name: 'Dana Okafor',
          email: 'supplier1@example.com',
          phone: '555-0100',
          store: store,
          name: 'Acme Wholesale'
        )

        expect(Spree::Supplier.new(
                 contact_name: 'Dana Okafor',
                 email: 'supplier2@example.com',
                 phone: '555-0100',
                 store: store,
                 name: 'Acme Wholesale'
               )).to be_invalid
        expect(Spree::Supplier.new(
                 contact_name: 'Dana Okafor',
                 email: 'supplier3@example.com',
                 phone: '555-0100',
                 store: spree_stores(:other),
                 name: 'Acme Wholesale'
               )).to be_valid
      end

      # A soft-deleted supplier keeps its name. The unique index cannot be
      # narrowed to live rows on every database Spree supports, so the
      # validation matches the index — and a merchant gets a message rather
      # than the constraint violation a narrowed validation would let through.
      it 'keeps the name reserved after the supplier is deleted' do
        Spree::Supplier.create!(
          contact_name: 'Dana Okafor',
          email: 'supplier4@example.com',
          phone: '555-0100',
          store: store,
          name: 'Acme Wholesale'
        ).destroy

        reused = Spree::Supplier.new(
          contact_name: 'Dana Okafor',
          email: 'supplier5@example.com',
          phone: '555-0100',
          store: store,
          name: 'Acme Wholesale'
        )
        expect(reused).to be_invalid
        expect(reused.errors[:name]).to be_present
      end

      it 'refuses an email that is not one' do
        expect(Spree::Supplier.new(
                 name: 'Supplier 6',
                 contact_name: 'Dana Okafor',
                 phone: '555-0100',
                 email: 'not-an-email'
               )).to be_invalid
        expect(Spree::Supplier.new(name: 'Supplier 7', contact_name: 'Dana Okafor', phone: '555-0100', email: nil)).to be_valid
      end
    end

    describe 'normalization' do
      it 'stores the email lower-cased and trimmed' do
        supplier = Spree::Supplier.create!(
          name: 'Supplier 8',
          contact_name: 'Dana Okafor',
          phone: '555-0100',
          email: '  Sales@Acme.test '
        )

        expect(supplier.email).to eq('sales@acme.test')
      end
    end

    describe '#address' do
      it 'builds an unsaved address from its own columns' do
        supplier = described_class.new(
          name: 'Acme Wholesale',
          address1: '1 Warehouse Way',
          city: 'Brooklyn',
          state_code: 'NY',
          country_code: 'US',
          postal_code: '11201'
        )

        expect(supplier).to be_postable
        expect(supplier.address).to have_attributes(
          company: 'Acme Wholesale', city: 'Brooklyn', country_code: 'US', postal_code: '11201'
        )
        expect(supplier.address).not_to be_persisted
      end

      # Every caller needs the guard: a blank supplier answers with a blank
      # address that would otherwise read as configured.
      it 'is not postable without a street, a city and a country' do
        expect(Spree::Supplier.new(
                 name: 'Supplier 9',
                 contact_name: 'Dana Okafor',
                 email: 'supplier9@example.com',
                 phone: '555-0100'
               )).not_to be_postable
      end
    end

    describe 'deleting' do
      it 'refuses while purchase orders still point at it' do
        supplier = Spree::Supplier.create!(
          name: 'Supplier 10',
          contact_name: 'Dana Okafor',
          email: 'supplier10@example.com',
          phone: '555-0100',
          store: store
        )
        Spree::PurchaseOrder.create!(store: store, supplier: supplier, destination_location: spree_stock_locations(:shop))

        expect(supplier.destroy).to be false
        expect(supplier.errors[:base]).to be_present
      end

      # What the dashboard reads to word its confirmation, so it has to agree
      # with what `destroy` actually does above.
      it 'reports whether it can be deleted' do
        supplier = Spree::Supplier.create!(
          name: 'Supplier 11',
          contact_name: 'Dana Okafor',
          email: 'supplier11@example.com',
          phone: '555-0100',
          store: store
        )
        expect(supplier).to be_can_be_deleted

        Spree::PurchaseOrder.create!(store: store, supplier: supplier, destination_location: spree_stock_locations(:shop))
        expect(supplier).not_to be_can_be_deleted
      end
    end
  end
end
