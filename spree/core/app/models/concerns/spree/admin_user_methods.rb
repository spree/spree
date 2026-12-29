module Spree
  module AdminUserMethods
    extend ActiveSupport::Concern

    STATUSES = %w[active locked deactivated].freeze

    include Spree::Actor
    include Spree::PrefixedId
    include Spree::SignedIdAttachments
    include Spree::UserRoles
    include Spree::RansackableAttributes
    include Spree::OauthResourceOwner

    included do
      has_prefix_id :adm

      publishes_events 'admin_user.password_reset', 'seller_user.password_reset'
      # Carry a live reset token and have no external consumer: core sends
      # these emails itself, so no webhook endpoint ever receives them.
      publishes_event 'admin_user.password_reset_requested',
                      serializer: 'Spree::Api::V3::PasswordResetRequestedEventSerializer', webhook: false
      publishes_event 'seller_user.password_reset_requested',
                      serializer: 'Spree::Api::V3::PasswordResetRequestedEventSerializer', webhook: false

      has_person_name

      normalizes :email, :first_name, :last_name, with: ->(value) { value&.to_s&.squish&.presence }

      # Token auto-invalidates when password changes (salt changes)
      # Expiration is configurable via Spree::Config.admin_password_reset_expires_in (in minutes)
      generates_token_for :password_reset, expires_in: Spree::Config.admin_password_reset_expires_in.minutes do
        # `try` rather than `&.`: a model that lacks the method/column entirely
        # must fall through rather than raise NameError. `password_salt` covers
        # has_secure_password (which derives it from password_digest);
        # `encrypted_password` covers a legacy bcrypt column on a custom model.
        try(:password_salt)&.last(10) || try(:encrypted_password)&.last(10)
      end

      def self.find_by_password_reset_token(token)
        find_by_token_for(:password_reset, token)
      end

      def self.find_by_password_reset_token!(token)
        find_by_token_for!(:password_reset, token)
      end

      # Associations
      has_many :identities, class_name: 'Spree::UserIdentity', as: :user, dependent: :destroy
      # Signed-in sessions, on the admin and the seller API alike.
      has_many :refresh_tokens, class_name: 'Spree::RefreshToken', as: :user, dependent: :delete_all
      # The order operations became polymorphic in 6.0, so these read through
      # the association rather than a bare foreign key: matching on the id
      # alone would hand this user the rows an API key with the same numeric
      # id performed. The rest still point at admin users only and convert in
      # 6.1 (see docs/plans/6.0-action-actors.md).
      has_many :canceled_orders, class_name: 'Spree::Order', as: :canceler
      has_many :created_orders, class_name: 'Spree::Order', as: :created_by
      has_many :approved_orders, class_name: 'Spree::Order', as: :approver
      has_many :refunded_refunds, class_name: 'Spree::Refund', as: :refunder
      has_many :created_returns, class_name: 'Spree::Return', as: :created_by
      has_many :created_exchanges, class_name: 'Spree::Exchange', as: :created_by
      has_many :created_claims, class_name: 'Spree::Claim', as: :created_by
      # A credit without a type is an admin user's, from before the type column
      # existed. Read `as: :created_by` in 6.3, like the ones above.
      has_many :created_store_credits,
               -> { where(created_by_type: [Spree.admin_user_class.polymorphic_name, nil]) },
               class_name: 'Spree::StoreCredit', foreign_key: :created_by_id, inverse_of: false, dependent: nil
      has_many :created_gift_cards, class_name: 'Spree::GiftCard', foreign_key: :created_by_id
      has_many :created_gift_card_batches, class_name: 'Spree::GiftCardBatch', foreign_key: :created_by_id
      has_many :exports, class_name: 'Spree::Export', foreign_key: :user_id
      has_many :saved_reports, class_name: 'Spree::SavedReport', foreign_key: :user_id

      # Callbacks
      after_destroy :nullify_approver_id_in_approved_orders
      after_destroy :cleanup_admin_user_resources

      # Attachments
      has_one_attached :avatar, service: Spree.public_storage_service_name
      signed_id_attachments :avatar

      validates :avatar, content_type: Rails.application.config.active_storage.web_image_content_types

      #
      # Attributes
      #
      attr_accessor :confirm_email

      self.whitelisted_ransackable_associations = %w[spree_roles]
      self.whitelisted_ransackable_attributes = %w[id email first_name last_name]
    end

    def can_be_deleted?
      Spree::Store.current.users.where.not(id: id).exists?
    end

    # Whether the account can sign in. Duck-typed: a custom admin user class
    # may lack deactivation or lockout.
    # @return [String] +active+, +locked+ or +deactivated+
    def status
      if try(:deactivated?)
        'deactivated'
      elsif try(:locked?)
        'locked'
      else
        'active'
      end
    end

    # Sessions that can still be refreshed, most recently used first.
    # @return [ActiveRecord::Relation<Spree::RefreshToken>]
    def active_sessions
      refresh_tokens.active.order(created_at: :desc)
    end

    # Returns the full name of the user
    # @return [String]
    def full_name
      name&.full
    end

    private

    def nullify_approver_id_in_approved_orders
      return if self.class != Spree.admin_user_class

      clear_actor(Spree::Order, :approver)
    end

    def cleanup_admin_user_resources
      return if self.class != Spree.admin_user_class

      # Every actor column that names this user, derived from the `acted_by`
      # declarations rather than listed here, so the 6.1 conversion of the
      # remaining associations needs no edit in this file.
      clear_every_actor

      # The plain foreign keys that are still admin-user-only. They join the
      # loop above once they convert in 6.1.
      created_gift_cards.update_all(created_by_id: nil, updated_at: Time.current)
      created_gift_card_batches.update_all(created_by_id: nil, updated_at: Time.current)
      saved_reports.update_all(user_id: nil, updated_at: Time.current)

      # resources to destroy
      exports.destroy_all
    end

    # Erases this user from every actor column any model declares with
    # `acted_by`.
    def clear_every_actor
      Spree::ActedBy.models.each do |model|
        model.acted_by_associations.each { |name| clear_actor(model, name) }
      end
    end

    # Erases this user from one polymorphic actor column, clearing both halves
    # together — a type left behind names a class no id points at.
    #
    # Matched on the id with either this class or no class at all, because a
    # row written before the type column existed carries only the id until
    # `spree:upgrade:backfill_actor_types` runs. Skipping those would leave a
    # deleted person's id on the record through exactly the upgrade window the
    # backfill exists for. The id alone cannot collide here: it is paired with
    # a type that is ours or absent, and absent meant an admin user.
    #
    # @param model [Class]
    # @param name [Symbol] the acted_by association
    def clear_actor(model, name)
      columns = Spree::ActedBy.columns_for(name, nil)
      # Append-only tables (revisions) have no updated_at to stamp.
      columns = columns.merge(updated_at: Time.current) if model.column_names.include?('updated_at')

      model.
        where(:"#{name}_id" => id).
        where(:"#{name}_type" => [self.class.polymorphic_name, nil]).
        update_all(columns)
    end
  end
end
