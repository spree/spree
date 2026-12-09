module Spree
  # Keeps a caller who holds one permission from reaching records another
  # permission guards through an association.
  #
  # An endpoint is gated on its own resource's key, but an association pulls
  # in records of another kind: a customer's orders, an order's payments, a
  # gift card's customers. Expanding one renders those records, and filtering
  # or sorting through one answers yes or no about them, which is enough to
  # read a customer's email one letter at a time. Both are checked here, by
  # association name, against the catalog key the association needs.
  #
  # Also a Ransack auth object: {Spree::RansackableAttributes} offers only the
  # associations {#ransackable_association?} allows, so a condition or sort
  # through any other one is ignored.
  #
  # @example
  #   permissions = Spree::AssociationPermissions.new { |key| api_key.has_scope?(key) }
  #   Spree::StockReservation.ransack(params, auth_object: permissions)
  class AssociationPermissions
    # Association name => the catalog key it needs. A list needs any one of
    # its keys.
    KEYS = {
      'order' => 'read_orders',
      'orders' => 'read_orders',
      'payment' => 'read_payments',
      'payments' => 'read_payments',
      'payment_splits' => 'read_payments',
      'fulfillment' => 'read_fulfillments',
      'fulfillments' => 'read_fulfillments',
      'shipments' => 'read_fulfillments',
      'refund' => 'read_refunds',
      'refunds' => 'read_refunds',
      'customer' => 'read_customers',
      'customers' => 'read_customers',
      # The deprecated name of a gift card's and a price rule's customers.
      'users' => 'read_customers',
      'gift_card' => 'read_gift_cards',
      'gift_cards' => 'read_gift_cards',
      'store_credit' => 'read_store_credits',
      'store_credits' => 'read_store_credits',
      # A payment method's record is settings, also read alongside the
      # payments made through it; a key for customers alone, whose saved
      # cards name one, must not read it through them.
      'payment_method' => %w[read_settings read_payments],
      'payment_methods' => %w[read_settings read_payments],
      # The admin user serializer is nested in gift cards, task runs and
      # tokens; its sessions carry IP addresses and its inviter is
      # another staff member.
      'sessions' => 'read_staff',
      'inviter' => 'read_staff',
      # A provider's setup, which may call the provider, is settings.
      'agent_payment_requirements' => 'read_settings',
      # The operator's view of a seller carries billing and payout
      # settings. An order, a product or a stock location names its
      # seller by id, which is all a caller without this key is owed.
      'seller' => 'read_sellers',
      'sellers' => 'read_sellers',
      'added_by_seller' => 'read_sellers',
      'spree_roles' => 'read_staff',
      'line_item' => 'read_orders',
      'line_items' => 'read_orders',
      'promotion' => 'read_promotions',
      'promotions' => 'read_promotions',
      'coupon_codes' => 'read_promotions'
    }.freeze

    # Attribute name => the catalog key it needs, on whichever record it is
    # reached through. A variant's purchase cost is product data, although
    # stock and order lists may filter on the variant's name and SKU.
    ATTRIBUTE_KEYS = {
      'cost_price' => 'read_products',
      'cost_currency' => 'read_products'
    }.freeze

    # Ransack params holding a list of conditions or groups.
    NESTED_LISTS = %w[c g].freeze

    # @yieldparam key [String] a catalog key, such as `read_orders`
    # @yieldreturn [Boolean] whether the caller holds it
    def initialize(&holds)
      @holds = holds
    end

    # @param name [String, Symbol] an association name
    # @return [Boolean] whether the caller may reach records through it
    def permitted?(name)
      keys = Array(KEYS[name.to_s])
      keys.empty? || keys.any? { |key| @holds.call(key) }
    end
    alias ransackable_association? permitted?

    # @param name [String, Symbol] an attribute name
    # @return [Boolean] whether the caller may filter or sort on it
    def ransackable_attribute?(name)
      key = ATTRIBUTE_KEYS[name.to_s]
      key.nil? || @holds.call(key)
    end

    # The part of a Ransack query this caller may run against `model`: every
    # top-level condition, group and sort that loses nothing to
    # {#ransackable_association?} or {#ransackable_attribute?}. For a query
    # stored now and run later without the caller, such as an export's
    # filters.
    #
    # The attributes each parse keeps are compared by name: Ransack drops a
    # refused attribute from a condition naming several and keeps the
    # condition, which a later run without the caller restores. Each entry
    # of a condition list (`c`) or group list (`g`) is judged on its own, so
    # one refused entry does not take its siblings with it.
    #
    # @param model [Class] the model the query runs against
    # @param params [Hash, nil] Ransack params
    # @return [Hash, nil]
    def permitted_search_params(model, params)
      return params unless params.is_a?(Hash) && model.respond_to?(:ransack)

      params.each_with_object({}) do |(key, value), permitted|
        if NESTED_LISTS.include?(key.to_s) && (value.is_a?(Array) || value.is_a?(Hash))
          entries = value.is_a?(Hash) ? value.to_a : value.each_with_index.map { |entry, index| [index, entry] }
          kept = entries.select { |_, entry| runs_whole?(model, key => [entry]) }
          permitted[key] = value.is_a?(Hash) ? kept.to_h : kept.map(&:last) if kept.any?
        elsif runs_whole?(model, key => value)
          permitted[key] = value
        end
      end
    end

    private

    def runs_whole?(model, query)
      reach(model.ransack(query, auth_object: self)) == reach(model.ransack(query))
    end

    def reach(search)
      (attributes_in(search.base) + search.sorts.select(&:valid?).map(&:name)).sort
    end

    def attributes_in(grouping)
      grouping.conditions.flat_map { |condition| condition.attributes.select(&:valid?).map(&:name) } +
        grouping.groupings.flat_map { |group| attributes_in(group) }
    end
  end
end
