require 'spec_helper'

# The variant side of the shared catalog: which seller sells a variant, how
# they ship it, and what those two answers change about SKUs and stock.
# docs/plans/6.0-multi-vendor-marketplace.md, Decision 11.
describe Spree::Variant, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:seller) { spree_sellers(:northwind) }
  let(:other_seller) { spree_sellers(:lakeside) }

  describe 'seller — two modes that never mix' do
    let(:owned) { spree_products(:shirt).tap { |product| product.update!(seller: seller) } }
    let(:master) { spree_products(:cap) }

    # Owned product: every variant is the product's seller's, by definition.
    it 'answers the product\'s seller on an owned product' do
      variant = Spree::Variant.create!(sku: 'SKU-1', prices: [{ currency: 'USD', amount: 19.99 }], product: owned)

      expect(variant.resolved_seller).to eq(seller)
      expect(variant.resolved_seller_id).to eq(seller.id)
      expect(variant.seller_id).to be_nil
    end

    # No other seller can create a variant on an owned product, so a value
    # written there carries no meaning and is dropped, not stored.
    it 'blanks a seller written onto a variant of an owned product' do
      variant = Spree::Variant.create!(
        sku: 'SKU-2',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: owned,
        seller: other_seller
      )

      expect(variant.reload.seller_id).to be_nil
      expect(variant.resolved_seller).to eq(seller)
    end

    # Master product: the shared catalog, the only place the row's own
    # seller means anything.
    it 'answers the row\'s own seller on a master product' do
      mine = Spree::Variant.create!(sku: 'SKU-3', prices: [{ currency: 'USD', amount: 19.99 }], product: master, seller: seller)
      theirs = Spree::Variant.create!(
        sku: 'SKU-4',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: master,
        seller: other_seller
      )

      expect(mine.resolved_seller).to eq(seller)
      expect(theirs.resolved_seller).to eq(other_seller)
      expect(master.reload.variants).to include(mine, theirs)
    end

    it 'is first-party on a master row with no seller' do
      variant = Spree::Variant.create!(sku: 'SKU-5', prices: [{ currency: 'USD', amount: 19.99 }], product: master)

      expect(variant.resolved_seller).to be_nil
      expect(variant.resolved_seller_id).to be_nil
    end

    # The whole reason the resolved answer is one field on the API: a client
    # that reads it and writes it straight back must change nothing.
    it 'survives a read-then-write round trip on an owned product unchanged' do
      variant = Spree::Variant.create!(sku: 'SKU-6', prices: [{ currency: 'USD', amount: 19.99 }], product: owned)
      read_back = variant.resolved_seller_id

      variant.update!(seller_id: read_back)

      expect(variant.reload.seller_id).to be_nil
      expect(variant.resolved_seller_id).to eq(seller.id)
    end

    it 'refuses a seller from another store on a master product' do
      foreign = Spree::Seller.create!(name: 'Seller 1', store: spree_stores(:other))
      variant = Spree::Variant.new(sku: 'SKU-7', prices: [{ currency: 'USD', amount: 19.99 }], product: master, seller: foreign)

      expect(variant).not_to be_valid
      expect(variant.errors[:seller]).to be_present
    end
  end

  describe 'when the seller is destroyed' do
    let(:product) { spree_products(:shirt) }

    # A variant left pointing at a departed seller reads as first-party to the
    # buy box (the paranoid scope hides the row) while its id says otherwise.
    it 'releases the variant, so it does not stay attributed to nobody' do
      variant = Spree::Variant.create!(
        sku: 'SKU-8',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: product,
        seller: seller
      )

      seller.destroy!

      expect(variant.reload[:seller_id]).to be_nil
      expect(variant.seller_id).to be_nil
      expect(variant.seller).to be_nil
    end
  end

  describe 'delivery profile — the same two modes' do
    let(:product_profile) { Spree::DeliveryProfiles::Shipping.create!(name: 'Delivery Profile 1', store: store) }
    let(:row_profile) { Spree::DeliveryProfiles::Shipping.create!(name: 'Delivery Profile 2', store: store) }
    let(:owned) { spree_products(:shirt).tap { |product| product.update!(seller: seller, delivery_profile: product_profile) } }
    let(:master) { spree_products(:cap).tap { |product| product.update!(delivery_profile: product_profile) } }

    it 'ships as the product does on an owned product, whatever the row says' do
      variant = Spree::Variant.create!(
        sku: 'SKU-9',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: owned,
        delivery_profile: row_profile
      )

      expect(variant.reload.delivery_profile_id).to be_nil
      expect(variant.resolved_delivery_profile).to eq(product_profile)
    end

    it 'ships on the row\'s own profile on a master product' do
      variant = Spree::Variant.create!(
        sku: 'SKU-10',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: master,
        delivery_profile: row_profile
      )

      expect(variant.resolved_delivery_profile).to eq(row_profile)
      expect(variant.resolved_delivery_profile_id).to eq(row_profile.id)
    end

    it 'falls back to the master\'s profile when the row names none' do
      variant = Spree::Variant.create!(sku: 'SKU-11', prices: [{ currency: 'USD', amount: 19.99 }], product: master)

      expect(variant.resolved_delivery_profile).to eq(product_profile)
    end

    it 'refuses a profile from another store' do
      foreign = Spree::DeliveryProfiles::Shipping.create!(name: 'Delivery Profile 3', store: spree_stores(:other))
      variant = Spree::Variant.new(
        sku: 'SKU-12',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: master,
        delivery_profile: foreign
      )

      expect(variant).not_to be_valid
      expect(variant.errors[:delivery_profile]).to be_present
    end

    it 'answers digital? from the resolved profile' do
      digital = Spree::DeliveryProfiles::Digital.create!(name: 'Digital 1', store: store)
      variant = Spree::Variant.create!(
        sku: 'SKU-13',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: master,
        delivery_profile: digital
      )

      expect(variant).to be_digital
      expect(Spree::Variant.create!(
               sku: 'SKU-14',
               prices: [{ currency: 'USD', amount: 19.99 }],
               product: master
             )).not_to be_digital
    end
  end

  # Cartons are the same two-owner vocabulary as the packaging they describe:
  # the marketplace's are shared, a seller's are theirs alone. Another
  # seller's carton must never be reachable by id — its measurements would
  # feed this variant's freight rollups
  # (docs/plans/6.0-seller-package-types.md).
  describe 'which carton a variant may be packed into' do
    let(:owned) { spree_products(:shirt).tap { |product| product.update!(seller: seller) } }
    let(:master) { spree_products(:cap) }

    it 'accepts the marketplace’s carton on a seller’s variant' do
      carton = Spree::PackageType.create!(name: 'Carton', kind: 'carton', store: store)
      variant = Spree::Variant.new(
        sku: 'SKU-15',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: owned,
        carton_package_type: carton
      )

      expect(variant).to be_valid
    end

    it 'accepts the seller’s own carton' do
      carton = Spree::PackageType.create!(name: 'Carton', kind: 'carton', store: store, seller: seller)
      variant = Spree::Variant.new(
        sku: 'SKU-16',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: owned,
        carton_package_type: carton
      )

      expect(variant).to be_valid
    end

    it 'refuses another seller’s carton' do
      carton = Spree::PackageType.create!(name: 'Carton', kind: 'carton', store: store, seller: other_seller)
      variant = Spree::Variant.new(
        sku: 'SKU-17',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: owned,
        carton_package_type: carton
      )

      expect(variant).not_to be_valid
      expect(variant.errors[:carton_package_type]).to be_present
    end

    # A row on a master product carries its own seller, so the check reads
    # the resolved owner rather than the product's.
    it 'refuses another seller’s carton on a master product row' do
      carton = Spree::PackageType.create!(name: 'Carton', kind: 'carton', store: store, seller: other_seller)
      variant = Spree::Variant.new(
        sku: 'SKU-18',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: master,
        seller: seller,
        carton_package_type: carton
      )

      expect(variant).not_to be_valid
      expect(variant.errors[:carton_package_type]).to be_present
    end

    it 'refuses a seller’s carton on the operator’s own variant' do
      carton = Spree::PackageType.create!(name: 'Carton', kind: 'carton', store: store, seller: seller)
      variant = Spree::Variant.new(
        sku: 'SKU-19',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: master,
        carton_package_type: carton
      )

      expect(variant).not_to be_valid
      expect(variant.errors[:carton_package_type]).to be_present
    end

    it 'refuses a carton from another store' do
      carton = Spree::PackageType.create!(name: 'Carton', kind: 'carton', store: spree_stores(:other))
      variant = Spree::Variant.new(
        sku: 'SKU-20',
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: owned,
        carton_package_type: carton
      )

      expect(variant).not_to be_valid
      expect(variant.errors[:carton_package_type]).to be_present
    end
  end

  describe 'SKU uniqueness' do
    let(:product) { spree_products(:shirt) }
    let(:other_product) { spree_products(:cap) }

    it 'lets two sellers list the same manufacturer SKU' do
      Spree::Variant.create!(prices: [{ currency: 'USD', amount: 19.99 }], product: product, seller: seller, sku: 'ABC-123')
      theirs = Spree::Variant.new(
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: product,
        seller: other_seller,
        sku: 'ABC-123'
      )

      expect(theirs).to be_valid
    end

    it 'still refuses one seller listing the same SKU twice' do
      Spree::Variant.create!(prices: [{ currency: 'USD', amount: 19.99 }], product: product, seller: seller, sku: 'ABC-123')
      again = Spree::Variant.new(
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: other_product,
        seller: seller,
        sku: 'ABC-123'
      )

      expect(again).not_to be_valid
      expect(again.errors[:sku]).to be_present
    end

    it 'refuses a duplicate between first-party listings' do
      Spree::Variant.create!(prices: [{ currency: 'USD', amount: 19.99 }], product: product, sku: 'ABC-123')
      again = Spree::Variant.new(prices: [{ currency: 'USD', amount: 19.99 }], product: other_product, sku: 'ABC-123')

      expect(again).not_to be_valid
    end

    it 'separates sellers who own whole products rather than merging them into first-party' do
      product.update!(seller: seller)
      other_product.update!(seller: other_seller)
      Spree::Variant.create!(prices: [{ currency: 'USD', amount: 19.99 }], product: product, sku: 'ABC-123')

      expect(Spree::Variant.new(prices: [{ currency: 'USD', amount: 19.99 }], product: other_product, sku: 'ABC-123')).to be_valid
    end

    it 'lets a seller keep their own SKU on save' do
      variant = Spree::Variant.create!(
        prices: [{ currency: 'USD', amount: 19.99 }],
        product: product,
        seller: seller,
        sku: 'ABC-123'
      )

      expect(variant.update(weight: 3)).to be(true)
    end
  end

  describe '.for_seller' do
    let(:product) { spree_products(:shirt) }
    let(:owned_product) { spree_products(:cap).tap { |product| product.update!(seller: seller) } }

    # Spree::Export probes for this scope by name and hands it a Seller
    # record, so the record form is a contract rather than a convenience.
    it 'finds variants by their own seller, given a record or an id' do
      mine = Spree::Variant.create!(sku: 'SKU-30', prices: [{ currency: 'USD', amount: 19.99 }], product: product, seller: seller)
      Spree::Variant.create!(sku: 'SKU-31', prices: [{ currency: 'USD', amount: 19.99 }], product: product, seller: other_seller)

      expect(described_class.for_seller(seller)).to include(mine)
      expect(described_class.for_seller(seller).count).to eq(1)
      expect(described_class.for_seller(seller.id)).to include(mine)
    end

    it 'finds variants whose seller comes from the product' do
      inherited = owned_product.variants.first

      expect(described_class.for_seller(seller)).to include(inherited)
    end

    # The raw columns must not be filterable: they would match only variants
    # carrying their own seller, silently missing every one that inherits it
    # from the product — which on a single-owner catalog is all of them.
    it 'is the way to filter by seller; the raw columns are not exposed' do
      expect(described_class.whitelisted_ransackable_attributes).not_to include('seller_id')
      expect(described_class.whitelisted_ransackable_attributes).not_to include('delivery_profile_id')
    end

    it 'selects first-party listings when given nil' do
      first_party = Spree::Variant.create!(sku: 'SKU-32', prices: [{ currency: 'USD', amount: 19.99 }], product: product)
      Spree::Variant.create!(sku: 'SKU-33', prices: [{ currency: 'USD', amount: 19.99 }], product: product, seller: seller)

      expect(described_class.for_seller(nil)).to include(first_party)
      expect(described_class.for_seller(nil)).not_to include(owned_product.variants.first)
    end
  end
end
