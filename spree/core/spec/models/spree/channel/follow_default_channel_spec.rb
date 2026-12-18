require 'spec_helper'

RSpec.describe Spree::Channel, 'following the default channel' do
  let(:store) { @default_store }
  let(:default_channel) { store.default_channel }
  let!(:follower) { create(:channel, store: store, code: 'follower', preferred_follow_default_channel: true) }
  let!(:other) { create(:channel, store: store, code: 'other') }
  # The factory publishes on the default channel, which the rule copies.
  let(:product) do
    create(:product, store: store).tap do |product|
      Spree::ProductPublication.where(product_id: product.id).delete_all
      product.product_publications.reset
    end
  end

  it 'is off by default' do
    expect(described_class.new.preferred_follow_default_channel).to be(false)
  end

  shared_examples 'follows the default channel' do
    it 'publishes the product with the same dates on every active channel that follows' do
      publish(published_at: 1.day.from_now.change(usec: 0), unpublished_at: 1.month.from_now.change(usec: 0))

      copy = product.reload.publication_for(follower)
      original = product.publication_for(default_channel)
      expect(copy).to have_attributes(published_at: original.published_at, unpublished_at: original.unpublished_at)
      expect(product.publication_for(other)).to be_nil
    end

    it 'leaves a channel that is not active' do
      follower.update!(active: false)

      publish

      expect(product.reload.publication_for(follower)).to be_nil
    end

    it 'leaves a product already on the following channel as it is' do
      kept = 2.days.from_now.change(usec: 0)
      follower.publish_records(Spree::Product, product.id, published_at: kept)

      publish(published_at: 1.day.from_now.change(usec: 0))

      expect(product.reload.publication_for(follower).published_at).to eq(kept)
    end
  end

  context 'when a product is published one record at a time' do
    def publish(published_at: nil, unpublished_at: nil)
      product.product_publications.create!(channel: default_channel, published_at: published_at, unpublished_at: unpublished_at)
    end

    it_behaves_like 'follows the default channel'

    it 'follows a publication set written with the product' do
      product.update!(publications: [{ channel_id: default_channel.prefixed_id }])

      expect(product.reload.publication_for(follower)).to be_present
    end

    it 'keeps the dates the merchant gave the following channel in the same set' do
      kept = 3.days.from_now.change(usec: 0)
      product.update!(publications: [{ channel_id: default_channel.prefixed_id },
                                     { channel_id: follower.prefixed_id, published_at: kept }])

      expect(product.reload.publication_for(follower).published_at).to eq(kept)
    end

    it 'leaves off a channel the same set took the product off' do
      follower.add_products(product.id)

      product.reload.update!(publications: [{ channel_id: default_channel.prefixed_id }])

      expect(product.reload.publication_for(follower)).to be_nil
    end

    it 'tells nobody while events are switched off' do
      expect { Spree::Events.disable { publish } }.not_to have_enqueued_job(Spree::Publications::AnnounceJob)
      expect(product.reload.publication_for(follower)).to be_present
    end

    it 'leaves off a channel a later set in the same transaction took the product off' do
      follower.add_products(product.id)
      product.reload

      ActiveRecord::Base.transaction do
        product.update!(publications: [{ channel_id: default_channel.prefixed_id }, { channel_id: follower.prefixed_id }])
        product.update!(publications: [{ channel_id: default_channel.prefixed_id }])
      end

      expect(product.reload.publication_for(follower)).to be_nil
    end

    it 'leaves off a channel a later set on a reloaded product took it off in the same transaction' do
      follower.add_products(product.id)

      ActiveRecord::Base.transaction do
        product.reload.update!(publications: [{ channel_id: default_channel.prefixed_id }, { channel_id: follower.prefixed_id }])
        Spree::Product.find(product.id).update!(publications: [{ channel_id: default_channel.prefixed_id }])
      end

      expect(product.reload.publication_for(follower)).to be_nil
    end

    it 'follows a channel whose removal was rolled back' do
      product
      other_product = create(:product, store: store)
      follower.add_products(other_product.id)

      ActiveRecord::Base.transaction do
        follower.remove_products(other_product.id)
        ActiveRecord::Base.transaction(requires_new: true) do
          follower.add_products(product.id)
          follower.remove_products(product.id)
          raise ActiveRecord::Rollback
        end
        publish
      end

      expect(product.reload.publication_for(follower)).to be_present
    end

    it 'copies the dates the publication was created with' do
      product
      created_with = 2.days.from_now.change(usec: 0)

      ActiveRecord::Base.transaction do
        publication = publish(published_at: created_with)
        publication.update!(published_at: 5.days.from_now)
      end

      expect(product.reload.publication_for(follower).published_at).to eq(created_with)
    end

    it 'copies the creation dates when another instance of the row runs the commit callback' do
      product
      created_with = 2.days.from_now.change(usec: 0)

      ActiveRecord::Base.transaction do
        publication = Spree::Events.disable { publish(published_at: created_with) }
        Spree::ProductPublication.find(publication.id).update!(published_at: 5.days.from_now)
      end

      expect(product.reload.publication_for(follower).published_at).to eq(created_with)
    end

    it 'keeps the creation dates when a later change to the row is rolled back' do
      product
      created_with = 2.days.from_now.change(usec: 0)

      ActiveRecord::Base.transaction do
        publication = publish(published_at: created_with)
        ActiveRecord::Base.transaction(requires_new: true) do
          Spree::ProductPublication.find(publication.id).update!(published_at: 5.days.from_now)
          raise ActiveRecord::Rollback
        end
      end

      expect(product.reload.publication_for(follower).published_at).to eq(created_with)
    end

    it 'follows again in a later transaction' do
      follower.add_products(product.id)
      follower.remove_products(product.id)

      publish

      expect(product.reload.publication_for(follower)).to be_present
    end

    it 'tells nobody when events were switched off while the row was written' do
      expect do
        ActiveRecord::Base.transaction { Spree::Events.disable { publish } }
      end.not_to have_enqueued_job(Spree::Publications::AnnounceJob)
    end

    it 'shows the copy on the product that was saved' do
      product.product_publications.load

      product.update!(publications: [{ channel_id: default_channel.prefixed_id }])

      expect(product.product_publications.map(&:channel_id)).to include(follower.id)
    end

    it 'follows a publication created on its own' do
      Spree::ProductPublication.create!(product: product, channel: default_channel)

      expect(product.reload.publication_for(follower)).to be_present
    end
  end

  context 'when products are published in bulk' do
    def publish(published_at: nil, unpublished_at: nil)
      default_channel.publish_records(Spree::Product, product.id, published_at: published_at, unpublished_at: unpublished_at)
    end

    it_behaves_like 'follows the default channel'

    it 'does not put back a product taken off the following channel when it is published again' do
      publish
      follower.remove_products(product.id)

      publish(published_at: 1.week.from_now)

      expect(product.reload.publication_for(follower)).to be_nil
    end

    it 'leaves the pending event of a product already on the channel it copies to' do
      follower.add_products(product.id)

      follower.insert_publications(Spree::Product, [[product.id, nil, nil]], publish_events: false)

      expect(product.reload.publication_for(follower).announced).to be(false)
    end

    it 'publishes nothing when the products go to another channel' do
      other.add_products(product.id)

      expect(product.reload.publication_for(follower)).to be_nil
    end
  end

  it 'copies neither removals nor new dates' do
    default_channel.add_products(product.id)

    default_channel.publish_records(Spree::Product, product.id, published_at: 1.week.from_now)
    default_channel.remove_products(product.id)

    expect(product.reload.publication_for(follower)).to have_attributes(published_at: nil)
  end
end
