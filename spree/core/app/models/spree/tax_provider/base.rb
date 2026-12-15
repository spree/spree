module Spree
  module TaxProvider
    # Contract for tax providers — the only sanctioned writers of
    # {Spree::TaxLine} rows. +estimate+ must use replace-all set semantics per
    # target item (delete the item's stale lines, insert fresh ones); that is
    # what keeps tax correct after address or item changes, and the post-sale
    # +estimate_refund+ / +estimate_replacement+ follow the same rule.
    # Commit/void/refund/commit_replacement are lifecycle no-ops for providers
    # without a remote ledger.
    #
    # Providers are stateless and constructed without arguments, so anything
    # request-specific arrives as an argument rather than through the instance.
    class Base
      extend Spree::ApiTyped

      # Domains this provider cannot handle, so a merchant is warned when
      # pairing it with a market instead of silently under-collecting. Declared
      # on the class because core reads it while presenting the choice, before
      # any provider is instantiated.
      #
      # @return [Array<Symbol>]
      def self.unsupported_capabilities
        []
      end

      # Problems in the store's own setup that stop this provider calculating,
      # so a merchant choosing it for a market is told before a shopper is.
      # Each is `{ key:, label:, description:, highlights:, blocking: }`, worked
      # out from the store when asked; a description is optional, and highlights
      # are the parts of the label the admin shows in bold, such as location
      # names. `blocking: false` marks a problem the provider still calculates
      # with, which the admin shows as something to review.
      #
      # @param store [Spree::Store]
      # @return [Array<Hash>]
      def self.setup_issues(_store)
        []
      end

      # Whether this provider can be selected for a store. External providers
      # override it to require a connected integration or credentials.
      #
      # @param store [Spree::Store]
      # @return [Boolean]
      def self.available_for_store?(_store)
        true
      end

      # The name a merchant sees when choosing an engine. Override in a provider
      # gem — a class name mangled into words rarely matches what the service is
      # actually called.
      #
      # @return [String]
      def self.display_name
        name.demodulize.titleize
      end

      # The exemption reason codes this engine understands, `{ code => label }`,
      # offered to a merchant adding a {Spree::TaxExemptionReason}. Nil for an
      # engine that does not read the code, Spree's own included: any code a
      # merchant chooses is then as good as another.
      #
      # @return [Hash{String => String}, nil]
      def self.exemption_reason_codes
        nil
      end

      # The registered engine an API caller names by its shorthand, or nil. Matches
      # the shorthand only, so a Ruby class name arriving over the API is unknown.
      #
      # @param api_type [String] e.g. "internal", "avalara"
      # @return [Class, nil]
      def self.registered(api_type)
        Spree::ApiTyped.find(Spree.tax_providers, api_type)
      end

      # Tax codes a merchant can search when classifying a tax category, as
      # `[{ code:, description: }]`. Nil for an engine with no catalogue of codes
      # to search, Spree's own included.
      #
      # @param store [Spree::Store]
      # @param query [String]
      # @return [Array<Hash>, nil]
      def self.tax_codes(_store, query:)
        nil
      end

      # Whether this engine offers {.tax_codes}, which decides whether the admin
      # searches as a merchant types a tax category's code.
      #
      # @return [Boolean]
      def self.tax_code_lookup?
        method(:tax_codes).owner != Spree::TaxProvider::Base.singleton_class
      end

      # The declared limits with the strings a merchant can act on. A capability
      # with no translation degrades to its humanized key rather than a missing
      # translation, so an extension that declares one without shipping strings
      # still reads sensibly.
      #
      # @return [Array<Hash>]
      def self.unsupported_capability_details
        unsupported_capabilities.map do |capability|
          {
            key: capability.to_s,
            label: I18n.t("spree.tax_capabilities.#{capability}.label", default: capability.to_s.humanize),
            description: I18n.t("spree.tax_capabilities.#{capability}.description", default: nil)
          }.compact
        end
      end

      # How this engine describes itself to the admin, mirroring
      # Spree::PreferenceSchema#subclasses_with_preference_schema: the class
      # being described owns its own presentation, not the controller.
      #
      # @param store [Spree::Store]
      # @return [Hash]
      def self.to_api_hash(store)
        {
          id: api_type,
          name: display_name,
          available: available_for_store?(store),
          unsupported_capabilities: unsupported_capability_details,
          setup_issues: setup_issues(store),
          exemption_reason_codes: exemption_reason_codes&.map { |code, label| { value: code.to_s, label: label.to_s } },
          tax_code_lookup: tax_code_lookup?,
          default: name == Spree.default_tax_provider.to_s
        }
      end

      # Recomputes tax for the given items and writes the TaxLine rows.
      # Replace-all set semantics per target item, and one row for every item
      # the provider formed a treatment for — zero-amount treatments included.
      # Rows carry the provider's +api_type+ as +provider_id+: once this
      # returns, a recalculation deletes the rows every other provider had
      # written before the call (they are still there while it runs), so a
      # market that switches providers leaves no stale tax on its open carts.
      # Never called on a completed order; the order-level money freeze gates it.
      #
      # @param owner [Spree::Cart, Spree::Order]
      # @param items [Array<Spree::LineItem, Spree::Fulfillment, Spree::Fee>, nil]
      #   nil = every taxable item on the owner
      # @param tax_date [Time, nil] date whose rates apply; nil = now
      # @param tax_identifier [Spree::TaxIdentifier, nil] resolved buyer
      #   registration, nil for a consumer sale
      # @param exemptions [Array] exemption evidence to apply
      # @param tax_inclusive [Boolean, nil] whether the owner's prices already
      #   include tax, which its market decides (Spree::Market#tax_inclusive);
      #   nil = ask the owner (+owner.tax_inclusive?+)
      # @param context [Hash] untyped provider extras from set_tax_line_context
      # @return [void] the written rows are the output
      # @raise [Spree::Tax::ProviderUnavailable] when the engine could not
      #   answer — refused, timed out, unreachable. Raise this (or a subclass,
      #   as a provider's own request error may) rather than a bare error: core
      #   turns it into a refusal the customer can retry, where anything else
      #   reaches them as a broken checkout. A provider a merchant switched off
      #   is not this — it has no opinion and writes no rows.
      def estimate(owner, items = nil, tax_date: nil, tax_identifier: nil, exemptions: [], tax_inclusive: nil, context: {})
        raise NotImplementedError, "Please implement 'estimate' in your tax provider: #{self.class.name}"
      end

      # Whether an item is a supply tax applies to (Spree::Product#taxable?).
      # The purchase's own `taxable_items` already leaves the others out; a
      # provider handed an explicit item list asks this before taxing one.
      #
      # @param item [Spree::LineItem, Spree::ExchangeLineItem, Spree::Fulfillment, Spree::Fee]
      # @return [Boolean]
      def taxable_item?(item)
        variant = item.respond_to?(:new_variant) ? item.new_variant : item.try(:variant)
        variant&.product.nil? || variant.product.taxable?
      end

      # Finalizes tax with the provider when the order is placed. No-op for a
      # provider without a remote ledger — the rows are already the record.
      #
      # **Must be idempotent.** Completion is replayable: a crash between the
      # order commit and the cart stamp leaves `Carts::Complete` to re-run its
      # finalize phase, which calls this again for an order already committed.
      # Key the filing on the order and treat a duplicate as success, rather
      # than filing a second document for one sale.
      #
      # @param order [Spree::Order]
      # @return [void]
      def commit(order); end

      # Reverses a committed tax document on cancellation.
      #
      # @param order [Spree::Order]
      # @return [void]
      def void(order); end

      # The tax rate, as a fraction, on a service the platform itself supplies
      # and invoices — today only a marketplace's commission to a seller.
      #
      # Distinct from +estimate+ because nothing here is a sale: there is no
      # order, no buyer and no item, only a B2B supply between the platform and
      # a business it invoices. Returning a rate rather than writing rows is
      # deliberate for the same reason — the caller snapshots the number onto
      # its own ledger row, which is not a TaxLine.
      #
      # Providers that cannot price a service supply return nil rather than
      # zero: zero is the claim that the supply is untaxed, and the caller has
      # a configured default to fall back on that a wrong zero would silence.
      #
      # @param address [Spree::Address, nil] where the business being invoiced
      #   is established — for commission, the seller's billing address
      # @param store [Spree::Store]
      # @return [BigDecimal, nil] e.g. 0.21 for 21%; nil if it has no opinion
      def service_tax_rate(address:, store:)
        nil
      end

      # Works out the tax given back on lines of a return, claim or exchange,
      # and writes it as credit TaxLine rows on them. The customer is refunded
      # exactly what these rows hold, so this — not +refund+ — decides the
      # figure.
      #
      # Each item credits its +credited_quantity+, and zero means no rows.
      # A return's delivery line (Spree::ReturnDeliveryLine) has no units: it
      # gives back +credited_share+ of its fulfillment's (+sale_line+'s) tax.
      # Replace-all per item, as +estimate+: the rows are rewritten when the
      # warehouse counts what arrived and again when the money goes back.
      #
      # A provider may quote the credit, for example at the original
      # +tax_date+, or give back the recorded share of what the sale charged —
      # {Spree::TaxProvider::RecordedShare}, which Internal uses. Either way
      # it answers in the same rows.
      #
      # @param order [Spree::Order] a placed order
      # @param items [Array<Spree::ReturnLineItem, Spree::ClaimLineItem, Spree::ExchangeLineItem,
      #   Spree::ReturnDeliveryLine>]
      # @param amounts [Hash{Object => BigDecimal}, nil] the money refunded per
      #   item when it is less than the item's worth — a restocking fee, a
      #   part refund. Tax is then credited in the same proportion. Nil
      #   credits every item's full worth.
      # @param tax_date [Time, nil] the date whose rates apply; nil = order.completed_at
      # @return [void]
      # @raise [Spree::Tax::ProviderError] when the credit could not be worked out
      def estimate_refund(order, items, amounts: nil, tax_date: nil)
        raise NotImplementedError, "Please implement 'estimate_refund' in your tax provider: #{self.class.name}"
      end

      # Taxes the replacement an exchange sends out, as a new sale, and writes
      # it as charge TaxLine rows on the exchange lines. Never touches the
      # order's own rows, which stay as the sale was placed. Replace-all per
      # item; each item is taxed on its +taxable_basis+ under its
      # +tax_category_id+, and one whose +credited_quantity+ is zero ships
      # nothing and ends with no rows.
      #
      # @param order [Spree::Order] a placed order
      # @param items [Array<Spree::ExchangeLineItem>]
      # @param tax_date [Time, nil] date whose rates apply; nil = now
      # @param tax_identifier [Spree::TaxIdentifier, nil] the order's frozen registration
      # @param exemptions [Array] exemption evidence to apply
      # @param tax_inclusive [Boolean, nil] as for +estimate+
      # @return [void]
      # @raise [Spree::Tax::ProviderError] when the tax could not be worked out
      def estimate_replacement(order, items, tax_date: nil, tax_identifier: nil, exemptions: [], tax_inclusive: nil)
        raise NotImplementedError, "Please implement 'estimate_replacement' in your tax provider: #{self.class.name}"
      end

      # Files an exchange's replacement as a sale. Called once the exchange is
      # fulfilled; must be idempotent, keyed on the exchange. No-op for a
      # provider without a remote ledger.
      #
      # @param order [Spree::Order]
      # @param items [Array<Spree::ExchangeLineItem>]
      # @return [void]
      def commit_replacement(order, items); end

      # Reports a partial credit against the committed document, keyed to the
      # original transaction rather than voiding and re-committing it. Called
      # after the money has moved.
      #
      # By then each item's credit rows hold what went back (see
      # +estimate_refund+), and a provider must credit no more than they do:
      # the customer was repaid that tax and no more. +amount+ is the money
      # refunded, which may be less than the items are worth when an admin kept
      # a restocking fee or refunded a goodwill figure of their own.
      #
      # @param order [Spree::Order]
      # @param return_items [Array<Spree::ReturnLineItem, Spree::ClaimLineItem, Spree::ExchangeLineItem,
      #   Spree::ReturnDeliveryLine>] a delivery line credits the freight it gives back
      # @param amount [BigDecimal, nil] the refund issued; nil = the lines' full worth
      # @param tax_date [Time, nil] the original supply date; nil = order.completed_at
      # @return [void]
      def refund(order, return_items, amount: nil, tax_date: nil); end
    end
  end
end
