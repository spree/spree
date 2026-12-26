module Spree
  class OauthAccessGrant < Spree.base_class
    include ::Doorkeeper::Orm::ActiveRecord::Mixins::AccessGrant

    self.table_name = 'spree_oauth_access_grants'

    belongs_to :application,
               class_name: 'Spree::OauthApplication',
               optional: false

    # The store the grant was approved for, copied to the tokens it yields.
    belongs_to :store, class_name: 'Spree::Store', optional: true

    # A grant written before it recorded a store takes its client's. Not for a
    # client read from its metadata document, which any store may approve.
    def store
      return super if store_id

      application.store unless application.nil? || application.from_document?
    end
  end
end
