module Spree
  module Api
    module V3
      module Seller
        # A file stored here is attached to nothing until the seller sends its
        # `signed_id` to an endpoint that checks the target is theirs, so the
        # gate is any write a seller uploads a file for: their profile, or a
        # products or stock import.
        class FilesController < Seller::BaseController
          include Spree::Api::V3::FileUploads

          UPLOAD_SCOPES = %i[seller_profile products stock].freeze

          scoped_resource :seller_profile

          request_params 'FileUploadCreateParams', action: :create do |body|
            body.include_attributes Spree::Api::V3::FileUploadRequestSchema
          end

          private

          def scoped_resource_name
            UPLOAD_SCOPES.find { |scope| holds_permission?("write_#{scope}") } || super
          end

          def file_upload_serializer
            Spree.api.seller_file_upload_serializer
          end
        end
      end
    end
  end
end
