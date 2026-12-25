module Spree
  class OauthAccessGrant < Spree.base_class
    include ::Doorkeeper::Orm::ActiveRecord::Mixins::AccessGrant

    self.table_name = 'spree_oauth_access_grants'

    belongs_to :application,
               class_name: 'Spree::OauthApplication',
               optional: false

    # The store the grant was approved for, copied to the tokens it yields.
    belongs_to :store, class_name: 'Spree::Store', optional: true

    # A grant written before it recorded a store takes its client's.
    def store
      store_id ? super : application&.store
    end
  end
end
