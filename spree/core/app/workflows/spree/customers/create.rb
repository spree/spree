module Spree
  module Customers
    # Creates a customer account — the single storefront registration flow
    # (docs/plans/6.0-service-workflows.md decision 13).
    #
    # Store self-registration may register the customer's company with the
    # account (`company:`), in one transaction: a refused company leaves no
    # account behind.
    #
    # Two callers today: store self-registration and the checkout "create an
    # account" box, which passes `order:` — the customer is built from the
    # order without a password (the account is claimed via password reset,
    # like an admin-created one), the order's addresses become the account's
    # defaults and the order is linked to the new account.
    #
    # The `validate` hook is the veto seam for registration policy —
    # bot/disposable-email screening, fraud checks, B2B approval. Handlers
    # read the built (unsaved) `customer` plus `order`/`created_by`; staff
    # bypass is a handler decision via `created_by`, the same pattern as
    # return eligibility. Core sends no welcome email — signup email is
    # host-app code on the `user.created` event or the `after_create` hook.
    class Create < Spree::Workflow
      hooks :validate, :after_create

      # The customer record — built (unsaved) while :validate runs.
      attr_reader :customer

      # @param store [Spree::Store] the store the registration happens on;
      #   exposed to hook handlers and scopes the newsletter-subscriber link
      # @param email [String, nil] defaults to the order email with `order:`
      # @param password [String, nil]
      # @param password_confirmation [String, nil]
      # @param first_name [String, nil] defaults from the order addresses
      #   with `order:`, as do last_name and phone
      # @param last_name [String, nil]
      # @param phone [String, nil]
      # @param accepts_email_marketing [Boolean, nil] defaults from the
      #   order's marketing opt-in with `order:`
      # @param metadata [Hash, nil]
      # @param custom_fields [Array<Hash>, nil] the shopper's values, as
      #   `{ key:, value: }`, for the store's storefront-writable customer
      #   fields. Passing a list, even an empty one, also refuses a
      #   registration missing a required field; nil skips both, for flows
      #   that render no fields
      # @param order [Spree::Order, nil] a placed order adopting the new
      #   account; when its email already belongs to a customer, the order is
      #   linked to that account and no new customer is created
      # @param password_required [Boolean, nil] whether a missing password
      #   fails the registration (the account is created password-less
      #   otherwise and claimed via password reset). Defaults to true except
      #   with `order:` — guest checkout collects no password, while
      #   self-registration must, because the caller issues a JWT on success
      # @param terms_of_service [Boolean, nil] whether the person ticked the
      #   storefront's terms box. Only a true value records a terms consent
      #   row — absent means "not asked", which is not agreement
      # @param created_by [Object, nil] the staff actor; nil for storefront
      #   self-registration
      # @param company [Hash, nil] a company to register with the account, as
      #   {Spree::Companies::Register} arguments without the store and customer
      # @return [Spree::ServiceModule::Result] value is the customer, or
      #   +:company+ when it was the company that was refused
      def perform(store:, email: nil, password: nil, password_confirmation: nil,
                  first_name: nil, last_name: nil, phone: nil,
                  accepts_email_marketing: nil, metadata: nil, custom_fields: nil,
                  order: nil, password_required: nil, created_by: nil,
                  terms_of_service: nil, ip_address: nil, user_agent: nil, company: nil)
        super

        step :adopt_existing_customer
        step :build_customer
        step :ensure_password

        # Veto point — registration policy. The customer is built but not
        # yet persisted.
        run_hooks :validate

        ApplicationRecord.transaction do
          step :create_customer
          step :link_order
          step :record_consent
          step :register_company if company
        end

        step :link_newsletter_subscriber
        step :subscribe_to_newsletter
        run_hooks :after_create
        success(order ? customer.reload : customer)
      end

      private

      # Checkout only: an account with the order's email already exists, so
      # the order joins it instead of registering a duplicate. Registration
      # policy hooks don't run — nothing is being registered.
      def adopt_existing_customer
        return unless order

        existing_customer = store.customers.lookup_by_email(order.email)
        return unless existing_customer

        assign_order_to(existing_customer)
        halt!(existing_customer)
      end

      def build_customer
        @customer = store.customers.new(customer_attributes)
        # Written in the same save as the account, so a refused field leaves no account behind.
        customer.storefront_custom_field_values = custom_fields unless custom_fields.nil?
      end

      def customer_attributes
        order_address = order && (order.bill_address || order.ship_address)

        {
          email: email || order&.email,
          password: password,
          password_confirmation: password_confirmation,
          first_name: first_name || order_address&.first_name,
          last_name: last_name || order_address&.last_name,
          phone: phone || order_address&.phone,
          accepts_email_marketing: accepts_email_marketing.nil? ? order&.accept_marketing? : accepts_email_marketing,
          metadata: metadata
        }.compact
      end

      # The model itself allows a blank password — a password-less account
      # cannot log in (Customer#valid_password? guards the blank digest) and
      # is claimed via password reset; whether registration accepts that
      # state is the password_required policy. No password is generated:
      # blank is the one unclaimed-account state everywhere, and a generated
      # value could fail a host's swapped-in Spree.password_validator.
      def ensure_password
        return if customer.password.present? || !password_required?

        customer.errors.add(:password, :blank)
        failure(customer)
      end

      def password_required?
        password_required.nil? ? order.nil? : password_required
      end

      def create_customer
        # Keeps the stamped column agreeing with the consent row written below
        # — otherwise a registration records 'registration' in one place and
        # 'account' in the other, for the same instant.
        customer.consent_source = consent_source
        failure(customer) unless customer.save
      end

      # Records what the person actually agreed to.
      #
      # Terms are recorded only when the caller says the box was ticked. A row
      # written for every registration would be fabricated evidence: the
      # checkout account box presents no terms checkbox at all, and a consent
      # record is worth having precisely because it is not assumed.
      #
      # Inside the transaction: a customer that exists without the record of
      # what they agreed to is exactly the gap these rows are meant to close.
      def record_consent
        if accepted_terms?
          Spree::ConsentRecord.record!(
            store: store,
            owner: customer,
            purpose: Spree::ConsentRecord::TERMS_OF_SERVICE,
            source: consent_source,
            email: customer.email,
            ip_address: ip_address,
            user_agent: user_agent,
            policies: consent_policies
          )
        end

        # Checkout already recorded the marketing opt-in against the order
        # before this workflow ran (OrderPlacedSubscriber), so writing one here
        # too would make a single tick look like two separate agreements.
        return if order
        return unless customer.accepts_email_marketing?

        Spree::ConsentRecord.record!(
          store: store,
          owner: customer,
          purpose: Spree::ConsentRecord::EMAIL_MARKETING,
          source: consent_source,
          email: customer.email,
          ip_address: ip_address,
          user_agent: user_agent
        )
      end

      # The storefront passes `terms_of_service` when its consent box is
      # ticked. Absent means "not asked", which is not the same as agreed.
      def accepted_terms?
        ActiveModel::Type::Boolean.new.cast(terms_of_service).present?
      end

      # An account created from a placed order was agreed to at checkout; one
      # created directly was agreed to at registration.
      def consent_source
        order ? Spree::ConsentRecord::CHECKOUT : Spree::ConsentRecord::REGISTRATION
      end

      # The documents as they read at the moment of agreement, so a merchant
      # who later edits their terms can still show which text this person saw.
      # The document the tick was next to, not every policy the store keeps.
      # A consent row exists to prove which text somebody accepted, so naming
      # the returns and shipping policies beside it — which no checkbox showed
      # — is the same fabricated evidence as recording a terms agreement for
      # an account that was never asked for one.
      #
      # Matched by name because policies are an open set with no fixed
      # vocabulary: a store may not have one called "Terms of Service", and
      # then there is nothing to snapshot rather than something to guess at.
      def consent_policies
        store.policies.with_matching_name(I18n.t('spree.terms_of_service')).to_a
      end

      def register_company
        result = Spree.company_register_workflow.call(**company, store: store, customer: customer)
        failure(:company, result.error.value) if result.failure?
      end

      def link_order
        return unless order

        adopt_addresses
        assign_order_to(customer)
      end

      # The order's addresses become the new account's defaults — but only
      # unowned ones: an address already in another customer's address book
      # must not be re-homed onto the new account.
      # update_columns because the order is already placed and the address
      # already validated — re-running validations here could reject a
      # linkage the checkout accepted.
      def adopt_addresses
        addresses = { bill_address_id: order.bill_address, ship_address_id: order.ship_address }.
          select { |_, address| address.present? && address.owner_id.nil? }
        return if addresses.empty?

        addresses.values.uniq.each do |address|
          address.update_columns(owner_type: Spree.customer_class.to_s, owner_id: customer.id, updated_at: Time.current)
        end

        customer.update_columns(addresses.transform_values(&:id).merge(updated_at: Time.current))
      end

      # Only the customer link is written. Deliberately NOT
      # Order#associate_customer! — that backfills the cart's missing
      # addresses from the customer's address book, which on an order the
      # buyer already placed would rewrite historical data. The event is
      # published by hand for the same reason Carts::Associate does it:
      # update_columns bypasses callbacks.
      def assign_order_to(account)
        order.update_columns(customer_id: account.id, updated_at: Time.current)
        order.customer = account
        order.publish_event("#{order.event_prefix}.updated")
      end

      # Someone who subscribed to the newsletter before registering gets their
      # subscription linked to the new account, with verified opt-in carried
      # over. Best-effort by design — see Spree::Newsletter::LinkUser.
      def link_newsletter_subscriber
        subscriber = Spree::NewsletterSubscriber.find_by(email: customer.email, store: store)
        Spree::Newsletter::LinkUser.new(subscriber: subscriber, user: customer).call
      end

      # The model subscribes a customer who opted in once their row commits,
      # but only if that was its last save in the transaction. When a caller's
      # transaction is still open (accepting a company invitation), a hook that
      # saves the customer again would lose the subscription. Subscribing twice
      # changes nothing.
      def subscribe_to_newsletter
        ActiveRecord.after_all_transactions_commit do
          Spree::NewsletterSubscriber.subscribe(email: customer.email, customer: customer, store: store) if customer.accepts_email_marketing?
        end
      end
    end
  end
end
