module Spree
  class FulfillmentChanger
    include ActiveModel::Validations

    validates :quantity, numericality: { greater_than: 0 }
    validates :variant, presence: true
    validates :desired_stock_location, presence: true
    validate  :current_shipment_not_already_shipped
    validate  :desired_shipment_different_from_current
    validate  :quantity_held_by_current_shipment
    validate  :enough_stock_at_desired_location, if: -> { variant.present? && handle_stock_counts? }

    def initialize(params = {})
      @current_stock_location = params[:current_stock_location]
      @desired_stock_location = params[:desired_stock_location]
      @current_shipment       = params[:current_shipment]
      @desired_shipment       = params[:desired_shipment]
      @variant                = params[:variant]
      @quantity               = params[:quantity]
      @available_quantity     = [
        desired_stock_location&.stock_level(variant)&.available_count.to_i,
        current_quantity
      ].max
    end

    def run!
      return false if invalid?

      desired_shipment.save! if desired_shipment.new_record?

      handle_stock
      reload_shipment_inventory_units
      after_process_shipments

      true
    end

    private

    attr_reader :variant, :quantity, :current_stock_location, :desired_stock_location,
                :current_shipment, :desired_shipment, :available_quantity

    def handle_stock
      ActiveRecord::Base.transaction do
        carry_allocation
        move_inventory_units_between_shipments
      end
    end

    # Re-pointing a promise between fulfillments moves no goods, so this runs
    # whether or not the origin changes. Only a promise that exists can move:
    # a fulfillment on an order that was never placed, or one created before
    # typed movements, carries nothing.
    def carry_allocation
      carried = [current_shipment.allocated_quantities[variant.id].to_i, quantity].min
      return unless carried.positive?

      current_stock_location.release(variant, carried, current_shipment)
      desired_stock_location.allocate(variant, carried, desired_shipment)
    end

    # Moves unit by unit, backordered ones first, so each moved unit keeps its
    # own line item and replacement flag. What the destination can supply from
    # its shelf arrives on hand; the rest arrives backordered.
    def move_inventory_units_between_shipments
      remaining_quantity = current_on_hand_quantity
      remaining_on_hand_quantity = new_on_hand_quantity

      backordered_units, on_hand_units = current_shipment_units.order(:id).partition(&:backordered?)

      (backordered_units + on_hand_units).each do |unit|
        break if remaining_quantity.zero?

        moved_quantity = [unit.quantity, remaining_quantity].min
        moved_on_hand_quantity = [moved_quantity, remaining_on_hand_quantity].min
        remaining_quantity -= moved_quantity
        remaining_on_hand_quantity -= moved_on_hand_quantity

        add_to_desired_shipment(unit, :on_hand, moved_on_hand_quantity)
        add_to_desired_shipment(unit, :backordered, moved_quantity - moved_on_hand_quantity)

        if moved_quantity == unit.quantity
          unit.destroy!
        else
          unit.update!(quantity: unit.quantity - moved_quantity)
        end
      end
    end

    def current_shipment_units
      @current_shipment_units ||= current_shipment.fulfillment_items.on_hand_or_backordered.where(variant_id: variant.id)
    end

    def add_to_desired_shipment(unit, status, moved_quantity)
      return unless moved_quantity.positive?

      desired_unit = desired_shipment.fulfillment_items.find_or_initialize_by(
        status: status, variant_id: unit.variant_id, line_item_id: unit.line_item_id, replacement: unit.replacement
      )

      if desired_unit.new_record?
        desired_unit.update!(order_id: unit.order_id, original_return_item_id: unit.original_return_item_id, quantity: moved_quantity)
      else
        desired_unit.update!(quantity: desired_unit.quantity + moved_quantity)
      end
    end

    def after_process_shipments
      if current_shipment.fulfillment_items.sum(:quantity).zero?
        current_shipment.destroy!
      else
        current_shipment.refresh_rates
      end

      desired_shipment.refresh_rates
      desired_shipment.update_amounts

      desired_shipment.order.reload
      desired_shipment.order.recalculate_totals!
    end

    def new_on_hand_quantity
      [available_quantity, current_on_hand_quantity].min
    end

    def current_on_hand_quantity
      [current_shipment_units.sum(:quantity), quantity].min
    end

    def reload_shipment_inventory_units
      shipments = [current_shipment, desired_shipment]
      shipments.each { |shipment| shipment.association(:fulfillment_items).reset }
      ActiveRecord::Associations::Preloader.new(records: shipments, associations: :fulfillment_items).call
    end

    def current_quantity
      desired_stock_location == current_stock_location ? quantity.to_i : 0
    end

    def handle_stock_counts?
      current_shipment.order.completed? && current_stock_location != desired_stock_location
    end

    def current_shipment_not_already_shipped
      return unless current_shipment.fulfilled?

      errors.add(:current_shipment, :has_already_been_shipped)
    end

    def enough_stock_at_desired_location
      return unless quantity.is_a?(Numeric)
      return if Spree::Stock::Quantifier.new(variant, desired_stock_location).can_supply?(quantity)

      errors.add(:desired_shipment, :has_not_enough_stock_at_desired_location)
    end

    # Only units of the requested variant can move, so a split never asks for
    # more than this fulfillment holds of it.
    def quantity_held_by_current_shipment
      return if variant.nil? || current_shipment.fulfilled? || !quantity.is_a?(Numeric) || !quantity.positive?

      held_quantity = current_shipment_units.sum(:quantity)

      if held_quantity.zero?
        errors.add(:variant, :not_in_current_shipment)
      elsif quantity > held_quantity
        errors.add(:quantity, :more_than_current_shipment_holds, count: held_quantity)
      end
    end

    def desired_shipment_different_from_current
      return unless desired_shipment.id == current_shipment.id

      errors.add(:desired_shipment, :can_not_transfer_within_same_shipment)
    end
  end
end
