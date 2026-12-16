module Spree
  module Api
    module V3
      module Seller
        # Open to every member of the team. A file stored here is attached to
        # nothing until the seller sends its `signed_id` to an endpoint that
        # checks the target is theirs and holds its own permission, so a
        # product image needs `write_products` and a profile logo
        # `write_seller_profile` where they are used, not here.
        class FilesController < Seller::BaseController
          include Spree::Api::V3::FileUploads

          skip_scope_check!

          request_params 'FileUploadCreateParams', action: :create do |body|
            body.include_attributes Spree::Api::V3::FileUploadRequestSchema
          end

          private

          def file_upload_serializer
            Spree.api.seller_file_upload_serializer
          end
        end
      end
    end
  end
end
