module Spree
  module Companies
    # Founds a company from the storefront
    # (docs/plans/6.2-b2b-company-self-registration.md): a signed-in customer
    # creates a root company and becomes its first member, holding its Admin
    # role. Whether the company may trade is the activation policy's answer,
    # so an approval flow turns this instant registration into an application
    # without touching it.
    #
    # The `validate` hook is the screening point (domain rules, fraud
    # checks); it fires only here — joining an existing company through
    # {Spree::CompanyInvitations::Accept} is not founding one. Free-form
    # registration answers land in `metadata['registration']`. Core
    # publishes `company.registered` and sends no mail.
    class Register < Spree::Workflow
      hooks :validate, :after_register

      # Registration answers are untrusted storefront input, stored verbatim
      # and repeated in the `company.registered` event metadata, so they are
      # held to a flat form's shape: a bounded set of short keys and scalar
      # values.
      MAX_REGISTRATION_ANSWERS = 50
      MAX_REGISTRATION_KEY_LENGTH = 100
      MAX_REGISTRATION_VALUE_LENGTH = 1_000

      # The company being founded — built (unsaved) while :validate runs.
      attr_reader :company

      # The founder's membership on it, with the Admin role.
      attr_reader :membership

      # @param store [Spree::Store] the store the business registers with
      # @param customer [Object] the authenticated customer founding it
      # @param name [String] the company name
      # @param registration [Hash, nil] free-form registration answers,
      #   stored under `metadata['registration']`
      # @param metadata [Hash, nil]
      def perform(store:, customer:, name:, registration: nil, metadata: nil)
        super

        step :check_registration_answers
        step :ensure_no_existing_root
        step :build_company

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

        # A registration can run inside the transaction that creates the
        # founder's account, and nothing may be announced before it commits.
        ApplicationRecord.current_transaction.after_commit do
          step :publish_registered
          run_hooks :after_register
        end
        success(company)
      end

      private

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
      # sees its root. The row is locked through a second instance: `lock!`
      # reloads, which would drop the changes the callbacks of an account
      # created in the same transaction still have to read.
      def lock_founder
        customer.class.lock.find(customer.id)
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
          registered_by: customer,
          metadata: company_metadata
        )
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
