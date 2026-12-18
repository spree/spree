module Spree
  module Imports
    # Gift cards, from the file Spree's own gift card export writes or any
    # CSV with its columns. A card is matched on `source_id` when the file
    # has one, otherwise on its code; a re-import updates the balance and
    # expiry and never changes a code.
    #
    # An import creates stored value, so its required scope is `gift_cards`:
    # the same permission as issuing a card by hand.
    class GiftCards < Spree::Import
      def row_processor_class
        Spree::Imports::RowProcessors::GiftCard
      end

      def self.revertable?
        true
      end

      # Deletes a card this import created, unless it was spent in Spree
      # since. A card the import only matched and updated is kept.
      #
      # @param gift_card [Spree::GiftCard]
      # @return [Symbol] `:reverted`, or why the card was kept
      def revert_item(gift_card)
        return :not_created unless gift_card.import_id == id

        gift_card.with_lock do
          next :used if gift_card.used_in_store?

          # An imported card may carry spending from the old platform, which
          # the delete guard would read as spending here.
          gift_card.update_columns(amount_used: 0, amount_authorized: 0, status: 'active')
          gift_card.destroy!
          :reverted
        end
      end
    end
  end
end
