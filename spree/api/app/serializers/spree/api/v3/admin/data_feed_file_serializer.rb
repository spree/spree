module Spree
  module Api
    module V3
      module Admin
        # One file of a product feed. Its address is the storefront's; where
        # the file is stored is never exposed.
        class DataFeedFileSerializer < V3::BaseSerializer
          typelize market_id: :string,
                   market_name: :string,
                   locale: [:string, enum: Spree::Locales::ALL, enum_type_name: 'LocaleCode'],
                   storefront_url: [:string, nullable: true,
                                             comment: 'The address to give the shopping service. Null while the storefront URL setting is blank.'],
                   generated_at: [:string, nullable: true, comment: 'When the file served now was generated. Null while there is none.'],
                   item_count: [:number, comment: 'How many items the file lists'],
                   error_code: [:string, nullable: true, enum: Spree::DataFeedFile::ERROR_CODES, enum_type_name: 'DataFeedErrorCode',
                                         comment: 'Why the last run wrote no file. The last good file is still served after `generation_failed`.']

          prefixed_id_attributes :market

          attributes :locale, :storefront_url, :item_count, :error_code

          attribute :generated_at do |file|
            file.served_file_generated_at&.iso8601(3)
          end

          attributes updated_at: :iso8601

          attribute :market_name do |file|
            file.market.name
          end
        end
      end
    end
  end
end
