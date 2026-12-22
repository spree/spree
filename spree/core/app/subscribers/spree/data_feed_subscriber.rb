# frozen_string_literal: true

module Spree
  # Marks a store's product feeds stale when something a feed lists changes,
  # and queues one regeneration ten minutes later (Spree::DataFeed.mark_stale).
  #
  # Translations and a product's market availability are saved with the
  # product, so `product.updated` covers them; channel publication is
  # `product.published` and `product.unpublished`. A store update covers its
  # storefront URL setting, which every product link starts with, and a
  # channel update covers a new default channel, whose catalog feeds list. A
  # channel's default catalog narrows what it sells, and a suspended or away
  # seller's products cannot be bought. A custom field saved on its own marks
  # the feeds itself (Spree::CustomField).
  #
  # Synchronous: it writes one timestamp at most and queues a job.
  class DataFeedSubscriber < Spree::Subscriber
    EVENTS = %w[
      product.created product.updated product.deleted product.archived product.activated product.drafted
      product.published product.unpublished product.back_in_stock product.out_of_stock
      variant.created variant.updated variant.deleted
      price.created price.updated price.deleted
      price_list_price.created price_list_price.updated price_list_price.deleted
      price_list.updated price_list.deleted
      stock_movement.created stock_level.updated
      media.created media.updated media.deleted
      market.created market.updated market.deleted
      channel.created channel.updated
      catalog.updated catalog_product.created catalog_product.deleted
      seller.updated
      store.updated
    ].freeze

    subscribes_to(*EVENTS, async: false)

    def handle(event)
      store = event.store
      Spree::DataFeed.mark_stale(store) if store
    end
  end
end
