module Spree
  module Api
    module V3
      # A document on the buyer's order: one staff made visible, or the
      # buyer's own upload.
      class OrderDocumentSerializer < BaseSerializer
        include Spree::Api::V3::OrderFileDownload

        typelize label: :string,
                 uploaded_by_customer: :boolean,
                 download_url: [:string, nullable: true]

        attributes :label

        attribute(:uploaded_by_customer, &:uploaded_by_customer?)

        private_file_attributes :file

        attribute :download_url do |document|
          order_file_download_path(:document, document) if document.file.attached?
        end
      end
    end
  end
end
