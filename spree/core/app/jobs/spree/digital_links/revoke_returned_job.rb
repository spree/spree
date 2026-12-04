module Spree
  module DigitalLinks
    # Revokes the downloads of the units a refunded return took back: of each
    # file on a returned item, only as many links stay standing as the units
    # every refunded return has left the customer. Counting across returns,
    # rather than taking this return's units off again, makes a rerun a no-op
    # and means a link a merchant already revoked for one of those units is
    # not followed by another — so a failed run is safe to retry.
    class RevokeReturnedJob < Spree::BaseJob
      retry_on StandardError, wait: :polynomially_longer, attempts: 5

      # @param return_record [Spree::Return]
      def perform(return_record)
        line_item_ids = return_record.return_line_items.filter_map(&:line_item_id).uniq
        return if line_item_ids.empty?

        credited = credited_units(line_item_ids)
        quantities = Spree::LineItem.where(id: line_item_ids).pluck(:id, :quantity).to_h
        standing = Spree::DigitalLink.not_revoked.where(line_item_id: line_item_ids).order(:id).
                   pluck(:id, :line_item_id, :digital_asset_id)

        to_revoke = standing.group_by { |_, line_item_id, asset_id| [line_item_id, asset_id] }.
                    flat_map do |(line_item_id, _), links|
                      keep = [quantities[line_item_id].to_i - credited[line_item_id], 0].max
                      links.drop(keep).map(&:first)
                    end
        Spree::DigitalLink.where(id: to_revoke).revoke_all! if to_revoke.any?
      end

      private

      # @return [Hash{Integer => Integer}] units credited by refunded returns, by line item id
      def credited_units(line_item_ids)
        Spree::ReturnLineItem.joins(:return).includes(:return).
          where(line_item_id: line_item_ids, Spree::Return.table_name => { status: 'refunded' }).
          each_with_object(Hash.new(0)) { |line, sums| sums[line.line_item_id] += line.credited_quantity }
      end
    end
  end
end
