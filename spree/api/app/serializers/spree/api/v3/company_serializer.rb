module Spree
  module Api
    module V3
      # The company node as members and event subscribers see it: the
      # storefront self-service surface renders it directly, lifecycle events
      # use it as their payload, and the admin serializer extends it so
      # back-office fields stay in one place.
      class CompanySerializer < BaseSerializer
        typelize name: :string,
                 kind: [:string, enum: Spree::Company::KINDS, enum_type_name: 'CompanyKind'],
                 status: [:string, enum: Spree::Company.statuses, enum_type_name: 'CompanyStatus'], parent_id: [:string, nullable: true],
                 po_number_required: :boolean,
                 permissions: [:string, multi: true, optional: true],
                 awaiting_email_confirmation: [:boolean, optional: true,
                                                         comment: 'Whether the company cannot trade, even when active, until the signed-in ' \
                                                                  'customer, who registered it or a company above it, confirms their email. ' \
                                                                  'False for other members, and for a company that was denied, suspended or closed']

        # `po_number_required` is buyer-facing by design: the checkout marks
        # the PO field required from it.
        attributes :name, :kind, :status, :po_number_required

        prefixed_id_attributes :parent

        # The path above this node, root first — lets a client render
        # "Acme / EMEA / Berlin" without a request per level. Bounded by the
        # tree's depth cap.
        typelize({ id: :string, name: :string, kind: :string }, multi: true)
        attribute :ancestors do |company|
          company.ancestors.reverse.map do |node|
            { 'id' => node.prefixed_id, 'name' => node.name, 'kind' => node.kind }
          end
        end

        # The signed-in buyer's company permission keys on this node,
        # inherited ones included — what a storefront gates its pages on. Only
        # Store API requests send it; event payloads have no buyer.
        attribute :permissions, if: proc { params[:storefront_access_policy] } do |company|
          params[:storefront_access_policy].permission_keys(on: company)
        end

        # Only the registrant is told: whether a colleague confirmed their
        # email is not a member's to know.
        attribute :awaiting_email_confirmation, if: proc { params[:storefront_access_policy] } do |company|
          company.awaiting_email_confirmation_from?(params[:storefront_access_policy].user)
        end

        # Part of the profile, so a buyer without the key to read it gets the
        # company without them.
        many :storefront_custom_fields,
             key: :custom_fields,
             resource: proc { Spree.api.custom_field_serializer },
             if: proc { |company| expand?('custom_fields') && profile_readable?(company) }

        private

        def profile_readable?(company)
          policy = params[:storefront_access_policy]
          policy.nil? || policy.readable?(company)
        end
      end
    end
  end
end
