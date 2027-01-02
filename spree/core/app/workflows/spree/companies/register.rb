module Spree
  module Companies
    # Founds a company from the storefront
    # (docs/plans/6.2-b2b-company-self-registration.md): a customer, signed in
    # or just registering ({Spree::Customers::Create}), creates a root company
    # and becomes its first member, holding its Admin role. Refused unless the
    # store turned +company_registration+ on. The company waits as +pending+ for
    # staff, or is active at once when the store turned +auto_approve_companies+
    # on. Either way it can't trade until the founder has confirmed their email
    # address.
    #
    # The `validate` hook is the screening point (domain rules, fraud
    # checks); it fires only here — joining an existing company through
    # {Spree::CompanyInvitations::Accept} is not founding one. Values for the
    # company fields the merchant defined are written with the company;
    # free-form answers land in `metadata['registration']`. Core
    # publishes `company.registered`; the mail about it is a subscriber's.
    class Register < Spree::Workflow
      hooks :validate, :after_register

      # Registration answers are untrusted storefront input, stored verbatim
      # and repeated in the `company.registered` event metadata, so they are
      # held to a flat form's shape: a bounded set of short keys and scalar
      # values.
      MAX_REGISTRATION_ANSWERS = 50
      MAX_REGISTRATION_KEY_LENGTH = 100
      MAX_REGISTRATION_VALUE_LENGTH = 1_000

      MAX_TAX_IDENTIFIERS = 10

      # The company being founded — built (unsaved) while :validate runs.
      attr_reader :company

      # The founder's membership on it, with the Admin role.
      attr_reader :membership

      # @param store [Spree::Store] the store the business registers with
      # @param customer [Object] the customer founding it
      # @param name [String] the company name
      # @param registration [Hash, nil] free-form registration answers,
      #   stored under `metadata['registration']`
      # @param metadata [Hash, nil]
      # @param custom_fields [Array<Hash>, nil] values for the company fields
      #   shoppers fill in, as `[{ key: 'namespace.key', value: }]`. An empty
      #   list is refused when the store requires one; nil skips the check
      # @param tax_identifiers [Array<Hash>, nil] the company's tax numbers, as
      #   `[{ kind:, value: }]`, one per kind
      def perform(store:, customer:, name:, registration: nil, metadata: nil, custom_fields: nil, tax_identifiers: nil)
        super

        step :ensure_registration_open
        step :check_registration_answers
        step :ensure_no_existing_root
        step :build_company
        step :build_tax_identifiers if tax_identifiers.present?

        # Veto point — registration screening. The company is built but not
        # yet persisted.
        run_hooks :validate

        ApplicationRecord.transaction do
          # The early guard is check-then-insert; serializing concurrent
          # registrations on the founder's row and re-checking under the lock
          # keeps a double-clicked form from founding two businesses.
          step :lock_founder
          step :confirm_sole_founding
          step :create_company
          step :create_membership
        end

        # A customer registering with their company is still inside that
        # transaction here, and nobody may hear of a company it takes back.
        ActiveRecord.after_all_transactions_commit do
          step :publish_registered
          step :request_email_confirmation, with: -> { Spree.customer_request_email_confirmation_workflow }
        end
        # Not held back: inside that transaction, a handler that refuses or
        # fails still takes the account and the company back together.
        run_hooks :after_register
        success(company)
      end

      private

      def ensure_registration_open
        return if store.preferred_company_registration

        reject!(:company_registration_disabled, message: I18n.t('spree.company_registration.disabled'))
      end

      def check_registration_answers
        return if registration.blank?
        return if registration.is_a?(Hash) &&
                  registration.size <= MAX_REGISTRATION_ANSWERS &&
                  registration.all? { |key, value| registration_answer?(key, value) }

        reject!(:invalid_registration, message: I18n.t(
          'spree.company_registration.invalid_registration',
          count: MAX_REGISTRATION_ANSWERS, length: MAX_REGISTRATION_VALUE_LENGTH
        ))
      end

      def registration_answer?(key, value)
        return false if key.to_s.length > MAX_REGISTRATION_KEY_LENGTH

        case value
        when String, Numeric then value.to_s.length <= MAX_REGISTRATION_VALUE_LENGTH
        when true, false, nil then true
        else false
        end
      end

      # At most one root company per customer per store: a duplicate
      # submission must not found a second business, and a buyer who really
      # operates two asks staff. Any root membership counts — founded or
      # joined at the top of someone's tree, the customer already has a
      # business here (recorded decision, 2026-08-31); only division-level
      # memberships leave registration open.
      def ensure_no_existing_root
        refuse_second_founding! if holds_root_membership?
      end

      def holds_root_membership?
        customer.companies.roots.exists?(store_id: store.id)
      end

      # Serializes concurrent registrations by the same customer: the second
      # request blocks here until the first commits, and the re-check then
      # sees its root.
      def lock_founder
        customer.lock!
      end

      def confirm_sole_founding
        refuse_second_founding! if holds_root_membership?
      end

      def refuse_second_founding!
        reject!(:already_registered, message: I18n.t('spree.company_registration.already_registered'))
      end

      def build_company
        @company = store.companies.new(
          name: name,
          kind: 'company',
          status: store.preferred_auto_approve_companies ? 'active' : 'pending',
          registered_by: customer,
          metadata: company_metadata
        )
        # Written in the same save as the company, so a refused field leaves no company behind.
        company.storefront_custom_field_values = custom_fields unless custom_fields.nil?
      end

      # Checked one by one rather than by the company's save, so each error
      # names the number it is about.
      def build_tax_identifiers
        if tax_identifiers.size > MAX_TAX_IDENTIFIERS
          company.errors.add(:tax_identifiers, :invalid)
          failure(company)
        end

        kinds = []
        tax_identifiers.each_with_index do |attributes, index|
          identifier = company.tax_identifiers.new(**attributes.to_h.symbolize_keys.slice(:kind, :value), changed_by_customer: true)
          identifier.validate
          identifier.errors.add(:kind, :taken) if identifier.kind.present? && identifier.kind.in?(kinds)
          kinds << identifier.kind
          identifier.errors.each { |error| company.errors.add(:"tax_identifiers[#{index}].#{error.attribute}", error.type, message: error.message) }
        end

        failure(company) if company.errors.any?
      end

      def company_metadata
        combined = (metadata || {}).deep_stringify_keys
        combined['registration'] = registration.deep_stringify_keys if registration.present?
        combined
      end

      def create_company
        failure(company) unless company.save
      end

      def create_membership
        @membership = company.memberships.new(customer: customer, role: company.admin_role)
        failure(membership) unless membership.save
      end

      # The event's payload is the Store API's company, which names neither the
      # founder nor their answers, so both ride the event's metadata for
      # whoever reviews the registration.
      def publish_registered
        answers = company.metadata['registration']
        company.publish_event('company.registered', nil, { customer_id: customer.prefixed_id, registration: answers }.compact)
      end
    end
  end
end
