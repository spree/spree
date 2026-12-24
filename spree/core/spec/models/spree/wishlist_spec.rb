require 'spec_helper'

describe Spree::Wishlist, type: :model do
  use_record_fixtures

  let(:store) { @default_store }
  let(:other_store) { spree_stores(:other) }
  let(:user) { spree_customers(:jane) }
  let(:other_user) { spree_customers(:sam) }

  let(:wishlist) { Spree::Wishlist.create!(customer: user, name: 'My Wishlist', store: store, is_default: true) }
  let(:wishlist_belonging_to_other_store) do
    Spree::Wishlist.create!(
      customer: Spree.customer_class.create!(email: 'customer1@example.com', password: 'secret123', first_name: 'Jane', last_name: 'Doe',
                                             store: other_store),
      name: 'My Wishlist',
      store: other_store,
      is_default: true
    )
  end
  let(:wishlist_belonging_to_other_user) do
    Spree::Wishlist.create!(
      customer: other_user,
      name: 'My Wishlist',
      store: store,
      is_default: true
    )
  end

  let(:new_record) { Spree::Wishlist.new(user: spree_customers(:jane), name: 'Birthday') }

  it_behaves_like 'lifecycle events'

  describe '.ensure_default_exists_and_is_unique' do
    context 'when user creates a new default store' do
      let(:new_wl) { Spree::Wishlist.create!(name: 'My New WishList', customer: user, store: store, is_default: true) }

      before do
        wishlist
        new_wl
      end

      it 'preserves is_default: true for new wishlist' do
        expect(new_wl.reload.is_default).to be true
      end

      it 'sets is_default: false on the wishlist that was the previous default' do
        wishlist.reload

        expect(wishlist.is_default).to be false
      end

      it 'does not alter the state of wishlist belonging to other users' do
        wishlist_belonging_to_other_user.reload

        expect(wishlist_belonging_to_other_user.is_default).to be true
      end

      it 'does not alter the state of wishlists in other stores' do
        wishlist_belonging_to_other_store.reload

        expect(wishlist_belonging_to_other_store.is_default).to be true
      end
    end
  end

  describe '.include?' do
    let(:variant) { spree_variants(:large_mug) }

    before do
      wishlist_item = Spree::WishlistItem.create!(
        wishlist: Spree::Wishlist.create!(customer: spree_customers(:jane), name: 'Wishlist 5'),
        variant: variant
      )
      wishlist.wishlist_items << wishlist_item
      wishlist.save
    end

    it 'is true if the wishlist includes the specified variant' do
      expect(wishlist.include?(variant.id)).to be true
    end
  end

  describe '#product_ids' do
    let(:product) { spree_products(:shirt) }
    let(:variant) { Spree::Variant.create!(sku: 'SKU-1', prices: [{ currency: 'USD', amount: 19.99 }], product: product) }
    let(:variant_2) { Spree::Variant.create!(sku: 'SKU-2', prices: [{ currency: 'USD', amount: 19.99 }], product: product) }

    before do
      wishlist.wishlist_items << Spree::WishlistItem.create!(
        wishlist: Spree::Wishlist.create!(customer: spree_customers(:jane), name: 'Wishlist 6'),
        variant: variant
      )
      wishlist.wishlist_items << Spree::WishlistItem.create!(
        wishlist: Spree::Wishlist.create!(customer: spree_customers(:sam), name: 'Wishlist 7'),
        variant: variant_2
      )
    end

    it 'returns the product ids' do
      expect(wishlist.product_ids).to eq [product.id]
    end
  end

  describe '#wished_items_count' do
    # The pre-6.0 name stays callable for one release.
    it 'delegates to the renamed counter' do
      wishlist = Spree::Wishlist.create!(customer: spree_customers(:jane), name: 'Wishlist 8')
      Spree::WishlistItem.create!(variant: spree_variants(:shirt), wishlist: wishlist)
      expect(Spree::Deprecation).to receive(:warn).with(/wished_items_count/)

      expect(wishlist.wished_items_count).to eq(1)
    end
  end

end
