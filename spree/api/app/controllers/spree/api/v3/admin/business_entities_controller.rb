module Spree
  module Api
    module V3
      module Admin
        # The companies a store sells as: the legal details printed on its
        # invoices, and how each numbers them
        # (docs/plans/6.1-invoices-and-receipts.md).
        class BusinessEntitiesController < ResourceController
          scoped_resource :settings

          # The entity and its external references are written as one. A
          # reference is recorded once the entity is saved, and one refused then
          # (a company code the tax service does not hold) would otherwise leave
          # the entity saved behind a 422, to be created again on the next try.
          # A validator that asks a remote service does so inside the
          # transaction: these are a store's few legal entities, written rarely.
          around_action :write_with_references, only: [:create, :update]

          NUMBER_FORMAT_DESCRIPTION = 'Tokens: `{year}`, `{month}` and `{number}`, which is required. ' \
                                      'The tokens used decide when the numbering restarts.'.freeze

          request_params :business_entity do |body|
            body.external_references
            body.attribute :name, :string,
                           required: true, on: :create, example: 'Northwind Trading GmbH',
                           description: 'The legal name printed on invoices.'
            body.attribute :registration_number, :string, nullable: true, example: 'HRB 123456'
            body.attribute :default, :boolean,
                           description: "The entity of every market that names none. A store's first entity is its default; " \
                                        'setting true on another demotes the previous one.'
            body.attribute :invoice_number_format, :string, example: 'INV-{year}-{number}', description: NUMBER_FORMAT_DESCRIPTION
            body.attribute :receipt_number_format, :string, example: 'REC-{year}-{number}', description: NUMBER_FORMAT_DESCRIPTION
            body.attribute :credit_note_number_format, :string, example: 'CN-{year}-{number}', description: NUMBER_FORMAT_DESCRIPTION
            body.attribute :consumer_document, :string,
                           choices: Spree::BusinessEntity::CONSUMER_DOCUMENTS, example: 'receipt',
                           description: 'What a buyer without a company or tax number gets when the document is issued ' \
                                        'automatically or without a kind: `receipt`, `invoice`, or `none`. ' \
                                        'Business buyers always get an invoice.'
            body.attribute :invoice_title, :string,
                           nullable: true, example: 'VAT invoice',
                           description: 'What an invoice is called at its head, up to 60 characters. Blank prints "Invoice".'
            body.attribute :invoice_footer, :string,
                           nullable: true, example: 'IBAN DE89 3704 0044 0532 0130 00 · Payment due within 14 days',
                           description: 'Text printed at the foot of every invoice, receipt and credit note, up to 1000 ' \
                                        'characters: bank details, payment terms, the registry that holds the company.'
            body.attribute :address, :object,
                           as: 'BusinessEntityAddressParams',
                           description: "The entity's registered address, written inline. No personal name is needed." do |address|
              address.include_attributes Spree::Api::V3::AddressRequestSchema
            end
            body.attribute :tax_identifiers, :array,
                           as: 'BusinessEntityTaxIdentifierParams',
                           description: "The entity's tax registrations. The list replaces the stored one. " \
                                        'It holds one number per kind, except that a company registered for VAT in several ' \
                                        'EU countries sends one `eu_vat` number per country. An invoice prints the number ' \
                                        'of the country its goods ship from.' do |identifier|
              identifier.attribute :kind, :string, required: true, example: 'eu_vat'
              identifier.attribute :value, :string,
                                   required: true, example: 'DE811907980',
                                   description: 'The number as issued, with its country prefix for an EU VAT number.'
            end
            body.attribute :metadata, :hash
          end

          protected

          def model_class
            Spree::BusinessEntity
          end

          def serializer_class
            Spree.api.admin_business_entity_serializer
          end

          def scope_includes
            [:address, :tax_identifiers, :external_references]
          end

          def scope
            super.order(default: :desc, name: :asc)
          end

          def write_with_references(&)
            Spree::BusinessEntity.transaction(&)
          end

          # The Admin API turns a create naming a known external id into an
          # update, which suits a feed. A company's legal details are typed by
          # a person, and a second company given a code the first one holds
          # must not rewrite the first: the create is refused instead.
          def update_instead_when_external_id_known
            return if find_by_external_reference_params.blank?

            taken = Spree::ExternalReference.new.tap { |reference| reference.errors.add(:external_id, :taken) }
            raise Spree::Api::V3::Admin::Concerns::ExternalReferences::ConflictingReference, taken.errors.full_messages.to_sentence
          end

          def permitted_params
            permitted = super
            permitted[:tax_identifiers_attributes] = permitted.delete(:tax_identifiers) if permitted.key?(:tax_identifiers)
            permitted
          end
        end
      end
    end
  end
end
