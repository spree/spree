require 'spec_helper'

RSpec.describe Spree::WishlistItem, type: :model do
  use_record_fixtures

  let(:new_record) do
    wishlist = Spree::Wishlist.create!(user: spree_customers(:jane), name: 'Birthday')
    Spree::WishlistItem.new(wishlist: wishlist, variant: spree_variants(:shirt))
  end

  it_behaves_like 'lifecycle events'

  describe '.quantity' do
    let!(:variant) { spree_variants(:large_mug) }
    let!(:wishlist_item_with_variant) do
      Spree::WishlistItem.create!(
        wishlist: Spree::Wishlist.create!(customer: spree_customers(:jane), name: 'Wishlist 1'),
        variant: variant,
        quantity: 3
      )
    end

    describe '.price' do
      it { expect(wishlist_item_with_variant.price(currency: 'USD')).to eq(variant.amount_in('USD')) }
    end

    describe '.total' do
      it { expect(wishlist_item_with_variant.total(currency: 'USD')).to eql(variant.amount_in('USD') * 3) }
    end

    describe '.display_price' do
      it { expect(wishlist_item_with_variant.display_price(currency: 'USD')).to eq Spree::Money.new(variant.amount_in('USD'), currency: 'USD') }
    end

    describe '.display_total' do
      it { expect(wishlist_item_with_variant.display_total(currency: 'USD')).to eq Spree::Money.new((variant.amount_in('USD') * 3), currency: 'USD') }
    end
  end

  describe 'the legacy Spree::WishedItem constant' do
    it 'resolves to this class' do
      expect(Spree::WishedItem).to be(described_class)
    end
  end

  # The rename would otherwise silently unsubscribe every webhook endpoint a
  # merchant had pointed at wished_item.*. Both names ship for one release.
  describe 'legacy wished_item events', events: true do
    let!(:wishlist_item) do
      Spree::WishlistItem.create!(
        variant: spree_variants(:shirt),
        wishlist: Spree::Wishlist.create!(customer: spree_customers(:jane), name: 'Wishlist 2')
      )
    end

    before do
      Spree::Events.reset!
      allow(Spree::Events).to receive(:enabled?).and_return(true)
    end

    after { Spree::Events.reset! }

    # One subscription set per example: calling this twice would count every
    # event twice over.
    def names_published
      received = []
      %w[wishlist_item wished_item].each do |prefix|
        %w[created updated deleted].each do |suffix|
          Spree::Events.subscribe("#{prefix}.#{suffix}", async: false) { |event| received << event.name }
        end
      end
      Spree::Events.activate!
      yield
      received
    end

    it 'publishes created under both names' do
      names = names_published do
        Spree::WishlistItem.create!(
          variant: spree_variants(:cap),
          wishlist: Spree::Wishlist.create!(customer: spree_customers(:sam), name: "Wishlist #{SecureRandom.hex(3)}")
        )
      end

      expect(names).to contain_exactly('wishlist_item.created', 'wished_item.created')
    end

    it 'publishes updated under both names' do
      names = names_published { wishlist_item.update!(quantity: 3) }

      expect(names).to contain_exactly('wishlist_item.updated', 'wished_item.updated')
    end

    it 'publishes deleted under both names' do
      names = names_published { wishlist_item.destroy! }

      expect(names).to contain_exactly('wishlist_item.deleted', 'wished_item.deleted')
    end
  end

end
