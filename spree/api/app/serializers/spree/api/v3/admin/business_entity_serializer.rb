module Spree
  module Api
    module V3
      module Admin
        class BusinessEntitySerializer < V3::BaseSerializer
          include Concerns::ExternalReferencesAttribute

          typelize name: :string,
                   registration_number: [:string, nullable: true],
                   default: :boolean,
                   invoice_number_format: :string,
                   receipt_number_format: :string,
                   credit_note_number_format: :string,
                   consumer_document: [:string, enum: Spree::BusinessEntity::CONSUMER_DOCUMENTS,
                                                enum_type_name: 'ConsumerDocument'],
                   invoice_title: [:string, nullable: true],
                   invoice_footer: [:string, nullable: true],
                   metadata: 'Record<string, unknown> | null'

          attributes :name, :registration_number, :default, :invoice_number_format, :receipt_number_format,
                     :credit_note_number_format, :consumer_document, :invoice_title, :invoice_footer, :metadata,
                     created_at: :iso8601, updated_at: :iso8601

          many :tax_identifiers, resource: proc { Spree.api.admin_tax_identifier_serializer }

          one :address,
              resource: proc { Spree.api.admin_address_serializer },
              if: proc { |entity| entity.address.present? }
        end
      end
    end
  end
end
