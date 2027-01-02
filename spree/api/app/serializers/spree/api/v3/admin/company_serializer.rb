module Spree
  module Api
    module V3
      module Admin
        class CompanySerializer < V3::CompanySerializer
          include Concerns::ExternalReferencesAttribute

          typelize children_count: :number, members_count: :number,
                   registered_by_id: [:string, nullable: true, comment: 'The customer who registered the company from the ' \
                                                                        'storefront. Null when staff created it'],
                   awaiting_email_confirmation: [:boolean, optional: false,
                                                           comment: 'Whether the company cannot trade, whatever its status, because ' \
                                                                    'the customer who registered it has not confirmed their email'],
                   metadata: 'Record<string, unknown> | null'

          attributes :metadata, created_at: :iso8601, updated_at: :iso8601

          prefixed_id_attributes :registered_by

          attribute :awaiting_email_confirmation, &:awaiting_email_confirmation?

          # Saves the dashboard a request per row just to render the tree
          # expander and "3 members".
          attribute :children_count do |company|
            company.children.size
          end

          # The member count covers the node's whole subtree
          attributes :members_count

          many :children,
               resource: proc { Spree.api.admin_company_serializer },
               if: proc { expand?('children') }

          many :addresses,
               resource: proc { Spree.api.admin_address_serializer },
               if: proc { expand?('addresses') }

          many :memberships,
               resource: proc { Spree.api.admin_company_membership_serializer },
               if: proc { expand?('memberships') }

          expandable_custom_fields admin: true

          # A buyer's storefront keys would read as staff permissions here.
          _attributes.delete_if { |key, _| key.to_sym == :permissions }
        end
      end
    end
  end
end
