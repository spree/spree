module Spree
  module Checkout
    # Value object representing a single additional requirement registered via {Registry}.
    #
    # Unlike {Step}, a Requirement attaches extra validation to an *existing* checkout step
    # rather than introducing a new step.
    #
    # The shopper reads the +spree.checkout_requirements.<code>+ translation; see
    # {Requirements} for what they read when there is none.
    #
    # @example Require a VAT number from businesses
    #   Spree::Checkout::Registry.add_requirement(
    #     step: :address,
    #     field: 'checkout.vat_number',
    #     applicable: ->(cart) { cart.b2b? },
    #     satisfied: ->(cart) { cart.has_custom_field?('checkout.vat_number') }
    #   )
    class Requirement
      # @return [String] checkout step this requirement belongs to
      attr_reader :step

      # @return [String] field identifier (e.g. +"po_number"+, +"tax_id"+)
      attr_reader :field

      # @return [String] what is wrong with the field
      attr_reader :code

      # @return [String, nil] fixed message shown instead of the translation (deprecated)
      attr_reader :message

      # @param step [String, Symbol] checkout step this requirement belongs to
      # @param field [String, Symbol] field identifier
      # @param satisfied [Proc] lambda accepting a cart, returns true when met
      # @param code [String, Symbol, nil] what is wrong with the field, and the key of its
      #   translation (defaults to +"<field>_required"+). Checkout treats some of Spree's own codes
      #   differently, such as +payment_required+, so reuse only +custom_field_required+
      # @param message [String, nil] deprecated: the same text in every language
      # @param applicable [Proc] lambda accepting a cart, returns true when this requirement applies
      #   (defaults to always applicable)
      def initialize(step:, field:, satisfied:, code: nil, message: nil, applicable: ->(_) { true })
        @step = step.to_s
        @field = field.to_s
        @code = (code || "#{field}_required").to_s
        @message = message
        @satisfied_proc = satisfied
        @applicable_proc = applicable

        warn_of_message if message
      end

      # @param cart [Spree::Cart]
      # @return [Boolean] whether the requirement has been met
      def satisfied?(cart) = @satisfied_proc.call(cart)

      # @param cart [Spree::Cart]
      # @return [Boolean] whether this requirement applies to the given cart
      def applicable?(cart) = @applicable_proc.call(cart)

      private

      def warn_of_message
        Spree::Deprecation.warn(
          'Passing message: to Spree::Checkout::Registry.add_requirement is deprecated and will be removed in Spree 6.5. ' \
          "Add a spree.checkout_requirements.#{code} translation instead."
        )
      end
    end
  end
end
