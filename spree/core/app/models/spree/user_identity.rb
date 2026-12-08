module Spree
  class UserIdentity < Spree::Base
    has_prefix_id :uid

    belongs_to :user, polymorphic: true, optional: false
    # A customer's identity belongs to the customer's store, so one social
    # account can hold a customer in each store. A staff identity has none.
    belongs_to :store, class_name: 'Spree::Store', optional: true

    before_validation :take_user_store

    validates :provider, presence: true
    validates :uid, presence: true, uniqueness: { scope: %i[provider user_type store_id] }

    validates :provider, inclusion: {
      in: lambda { |_record|
        (
          Spree.store_authentication_strategies.keys +
          Spree.admin_authentication_strategies.keys +
          Spree.seller_authentication_strategies.keys
        ).uniq.map(&:to_s)
      }
    }

    # Keys may come from config or from encrypted credentials. Rows written before
    # encryption was enabled stay readable and are encrypted on their next write.
    if ActiveRecord::Encryption.config.has_primary_key?
      encrypts :access_token, :refresh_token, support_unencrypted_data: true
    end

    # Find or create user from OAuth data. A customer is found and created in
    # +store+ (the current store by default); staff identities have no store.
    def self.find_or_create_from_oauth(provider:, uid:, info:, tokens: {}, user_class: nil, store: nil)
      user_class ||= Spree.customer_class
      user_type = user_class.name
      store_id = store_for(user_class, store)&.id

      identity = find_by(provider: provider, uid: uid, user_type: user_type, store_id: store_id)

      if identity
        refresh_identity(identity, info: info, tokens: tokens).user
      else
        # Create new user and identity
        create_user_from_oauth(
          provider: provider,
          uid: uid,
          info: info,
          tokens: tokens,
          user_class: user_class,
          store: store
        )
      end
    rescue ActiveRecord::RecordNotUnique
      refresh_identity(
        find_by!(provider: provider, uid: uid, user_type: user_type, store_id: store_id),
        info: info,
        tokens: tokens
      ).user
    end

    def self.refresh_identity(identity, info:, tokens: {})
      identity.update(
        info: info,
        access_token: tokens[:access_token],
        refresh_token: tokens[:refresh_token],
        expires_at: tokens[:expires_at]
      )
      identity
    end

    def self.create_user_from_oauth(provider:, uid:, info:, tokens: {}, user_class: nil, store: nil)
      user_class ||= Spree.customer_class
      store = store_for(user_class, store)

      transaction do
        attributes = {
          email: info[:email] || generate_temp_email(provider, uid),
          password: SecureRandom.hex(32), # Random password for OAuth users
          first_name: info[:first_name],
          last_name: info[:last_name]
        }
        user = (store ? store.customers : user_class).create!(attributes)

        user.identities.create!(
          provider: provider,
          uid: uid,
          info: info,
          access_token: tokens[:access_token],
          refresh_token: tokens[:refresh_token],
          expires_at: tokens[:expires_at]
        )

        user
      end
    end

    # @return [Spree::Store, nil] the store a customer of +user_class+ belongs
    #   to, or nil for a class whose rows have no store (staff)
    def self.store_for(user_class, store)
      return unless user_class == Spree.customer_class

      store || Spree::Current.store
    end
    private_class_method :store_for

    def self.generate_temp_email(provider, uid)
      "#{provider}-#{uid}@temporary.example.com"
    end

    def expired?
      expires_at && expires_at < Time.current
    end

    private

    def take_user_store
      return if user.nil?

      self.store_id = user.try(:store_id)
    end
  end
end
