require 'spec_helper'

# Imports and exports carry the same two axes: which marketplace the job
# belongs to, and — when a seller ran it — whose it is. A null seller means the
# operator's own, which is what lets one store-scoped list carry both.
RSpec.describe 'import and export tenancy' do
  use_record_fixtures

  let(:store) { @default_store }
  let(:other_store) { spree_stores(:other) }
  let(:seller) { spree_sellers(:newcomer) }
  let(:user) { spree_admin_users(:admin) }

  describe Spree::Import do
    it 'carries both axes for a seller import' do
      import = Spree::Imports::Products.create!(store: store, seller: seller, user: user)

      expect(import.store).to eq(store)
      expect(import.seller).to eq(seller)
    end

    it 'leaves the seller blank for the operator\'s own' do
      import = Spree::Imports::Products.create!(store: store, user: user)

      expect(import.seller).to be_nil
      expect(Spree::Import.for_store(store).first_party).to include(import)
    end

    # The point of the change: an operator's store-scoped list includes the
    # imports their sellers ran, so a failed seller upload is debuggable
    # without impersonating them.
    it 'puts a seller\'s import in the operator\'s list' do
      mine = Spree::Imports::Products.create!(store: store, user: user)
      theirs = Spree::Imports::Products.create!(store: store, seller: seller, user: user)

      expect(Spree::Import.for_store(store)).to include(mine, theirs)
      expect(Spree::Import.for_store(store).for_seller(seller)).to contain_exactly(theirs)
    end

    it 'refuses a seller from another marketplace' do
      import = Spree::Imports::Products.new(store: other_store, seller: seller, user: user)

      expect(import).not_to be_valid
      expect(import.errors[:seller]).to be_present
    end

    # The operator's list filters by who ran the job. Without the association
    # whitelisted, Ransack drops the predicate silently and the filter appears
    # to work while returning everything.
    it 'filters by the seller name' do
      theirs = Spree::Imports::Products.create!(store: store, seller: seller, user: user)
      mine = Spree::Imports::Products.create!(store: store, user: user)

      matched = Spree::Import.ransack(seller_name_cont: seller.name).result

      expect(matched).to include(theirs)
      expect(matched).not_to include(mine)
    end

    # `owner` shipped in 5.6 and the v3 serializer still emits it.
    describe 'the deprecated owner bridge' do
      it 'answers the seller when one ran it' do
        import = Spree::Imports::Products.create!(store: store, seller: seller, user: user)

        expect(import.owner).to eq(seller)
      end

      it 'answers the store otherwise' do
        expect(Spree::Imports::Products.create!(store: store, user: user).owner).to eq(store)
      end

      it 'still accepts a seller on write' do
        import = Spree::Imports::Products.new(store: store, user: user)
        expect(Spree::Deprecation).to receive(:warn).with(/Import#owner= is deprecated/)
        import.owner = seller

        expect(import.seller).to eq(seller)
        expect(import.store).to eq(store)
      end
    end
  end

  describe Spree::Export do
    # `belongs_to :seller` shipped in 5.6 with no column behind it, so this
    # raised PG::UndefinedColumn until the column landed.
    it 'can be filtered by seller' do
      expect { Spree::Export.ransack(seller_id_eq: seller.id).result.to_a }.not_to raise_error
    end

    it 'filters by the seller name' do
      theirs = Spree::Export.create!(type: 'Spree::Exports::Products', format: 'csv', store: store, seller: seller, user: user)
      mine = Spree::Export.create!(type: 'Spree::Exports::Products', format: 'csv', store: store, user: user)

      matched = Spree::Export.ransack(seller_name_cont: seller.name).result

      expect(matched).to include(theirs)
      expect(matched).not_to include(mine)
    end

    it 'refuses a seller from another marketplace' do
      export = Spree::Export.new(type: 'Spree::Exports::Products', format: 'csv', store: other_store, seller: seller, user: user)

      expect(export).not_to be_valid
      expect(export.errors[:seller]).to be_present
    end

    it 'puts a seller\'s export in the operator\'s list' do
      theirs = Spree::Export.create!(type: 'Spree::Exports::Products', format: 'csv', store: store, seller: seller, user: user)

      expect(Spree::Export.for_store(store)).to include(theirs)
    end

    it 'narrows an export to the seller where the model supports it' do
      mine = spree_products(:shirt).tap { |product| product.update!(seller: seller) }
      theirs = spree_products(:cap)
      export = Spree::Exports::Products.new(format: 'csv', store: store, seller: seller, user: nil)

      expect(export.records_to_export).to include(mine)
      expect(export.records_to_export).not_to include(theirs)
    end
  end
end
