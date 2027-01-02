module Spree
  module Checkout
    # Aggregates all checkout requirements for a cart — the single source of
    # truth for "what does this cart still need". Combines built-in checks
    # from {DefaultRequirements} with custom steps and requirements
    # registered in {Registry}. The resulting array of hashes is exposed on
    # the Cart API as the +requirements+ attribute; with +completion: true+
    # it includes the heavier completion-only checks (stock, discontinued,
    # guest policy) and is exactly what Spree::Carts::Complete gates
    # completion on.
    #
    # Each requirement hash has the shape:
    #   { step: String, field: String, code: String, message: String }
    #
    # A registered requirement needs only its step and field. Its code is
    # +"<field>_required"+ unless it names one, and its message is the
    # +spree.checkout_requirements.<code>+ translation, which can use
    # +%{label}+: the label of the custom field, in the shopper's language.
    # Without that translation the message says the field is required, or
    # invalid when the requirement names a code of its own.
    #
    # @example
    #   reqs = Spree::Checkout::Requirements.new(cart)
    #   reqs.call  # => [{ step: "address", field: "email", code: "email_required", message: "Email address is required" }]
    #   reqs.met?  # => false
    class Requirements
      # @param cart [Spree::Cart]
      def initialize(cart)
        @cart = cart
      end

      # @param completion [Boolean] include the completion-only checks
      # @return [Array<Hash{Symbol => String}>] all unmet requirements
      def call(completion: false)
        requirements = default(completion: completion) + from_registered_steps + from_additional_requirements
        requirements.map { |requirement| with_code_and_message(requirement) }
      end

      # @return [Boolean] true when all requirements are satisfied
      def met?
        call.empty?
      end

      private

      # @return [Array<Hash>] built-in checkout requirements
      def default(completion:)
        DefaultRequirements.new(@cart).call(completion: completion)
      end

      # @return [Array<Hash>] requirements from unsatisfied registered steps
      def from_registered_steps
        Registry.ordered_steps
          .select { |s| s.applicable?(@cart) }
          .reject { |s| s.satisfied?(@cart) }
          .flat_map { |s| s.requirements(@cart) }
      end

      # @return [Array<Hash>] requirements from unsatisfied registered requirements
      def from_additional_requirements
        Registry.requirements.
          select { |r| r.applicable?(@cart) }.
          reject { |r| r.satisfied?(@cart) }.
          map { |r| { step: r.step, field: r.field, code: r.code, message: r.message } }
      end

      def with_code_and_message(requirement)
        requirement = { code: "#{requirement[:field]}_required" }.merge(requirement.compact)
        requirement[:message] = translated_message(requirement) if requirement[:message].blank?
        requirement
      end

      def translated_message(requirement)
        field, code = requirement.values_at(:field, :code)
        # Looked up only for a translation that uses it.
        label = ->(*) { field_label(field) }

        message = I18n.t("spree.checkout_requirements.#{code}", label: label, default: nil)
        return message if message.is_a?(String)
        return I18n.t('spree.checkout_requirements.custom_field_required', label: label) if code.to_s == "#{field}_required"

        I18n.t('spree.checkout_requirements.custom_field_invalid', label: label)
      end

      def field_label(field)
        definition = shopper_field_definitions[field.to_s] if field.to_s.include?('.')

        definition&.label || field.to_s.rpartition('.').last.humanize(keep_id_suffix: true)
      end

      # Only the fields shoppers fill in, so the label of a field only staff
      # see is never shown to them.
      def shopper_field_definitions
        @shopper_field_definitions ||= @cart.storefront_writable_custom_field_definitions.index_by(&:full_key)
      end
    end
  end
end
