module Spree
  module Companies
    # Adds a person to a company node by email — the single convergent path
    # behind both the dashboard's and the storefront's "add member".
    #
    # An email that matches an existing customer becomes a membership
    # immediately; an unknown email becomes a {Spree::CompanyInvitation},
    # whose creation event sends the invite mail. Either record holds the
    # given company role, Buyer without one.
    class AddMember < Spree::Workflow
      hooks :validate, :after_add

      # The membership or invitation being added, for hook handlers.
      attr_reader :record

      # @param company [Spree::Company]
      # @param email [String, nil] who to add, when no +customer+ is given
      # @param customer [Spree.customer_class, nil] an existing customer, who
      #   becomes a member immediately — for a caller that picked them rather
      #   than typed an address
      # @param role [Spree::CompanyRole, nil] the role the member gets, Buyer
      #   when nil
      # @param inviter [Object, nil] the inviting customer, nil when staff
      # @param metadata [Hash, nil] extension payload — carried on the
      #   invitation only, where Enterprise reads it back on acceptance
      #   (memberships have no metadata column; a direct-membership payload is
      #   applied by the caller through the `company_membership.form_fields`
      #   contract, not stored here)
      # @param require_acceptance [Boolean] always invite, even an existing
      #   customer — for callers who cannot vouch that the email is the
      #   person they mean (a storefront member typing an address). The
      #   emailed token is what proves the invitee owns the address and
      #   agrees to join; a direct membership would hand the company to
      #   whoever happens to hold that email.
      # @return [Spree::ServiceModule::Result] value is the created
      #   Spree::CompanyMembership or Spree::CompanyInvitation
      def perform(company:, email: nil, customer: nil, role: nil, inviter: nil, metadata: nil, require_acceptance: false)
        super

        step :build_record
        run_hooks :validate

        ApplicationRecord.transaction do
          step :save_record
          run_hooks :after_add
        end

        success(record)
      end

      private

      def build_record
        normalized_email = (email.presence || customer&.email).to_s.strip.downcase
        # Acceptance outranks a customer handed in: they are invited by their
        # address like anyone else, so only the holder can agree to join.
        member = require_acceptance ? nil : (customer || company.store.customers.lookup_by_email(normalized_email))

        @record =
          if member
            company.memberships.new(customer: member, role: role)
          else
            company.invitations.new(email: normalized_email, role: role, inviter: inviter, metadata: metadata)
          end
      end

      def save_record
        failure(record) unless record.save
      end
    end
  end
end
