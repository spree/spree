module Spree
  module Api
    module V3
      module Admin
        # What publishing or unpublishing categories or collections on a
        # channel in bulk did. Records from other stores, and ones the caller
        # may not change, are left out of the count.
        class BulkPublicationResultSerializer
          include Alba::Resource
          include Typelizer::DSL

          typelize count: [:number, comment: 'Publications created or updated when publishing, removed when unpublishing']
          attributes :count
        end
      end
    end
  end
end
