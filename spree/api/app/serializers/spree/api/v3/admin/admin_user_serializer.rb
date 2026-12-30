module Spree
  module Api
    module V3
      module Admin
        class AdminUserSerializer < V3::BaseSerializer
          typelize email: :string,
                   first_name: [:string, nullable: true],
                   last_name: [:string, nullable: true],
                   full_name: [:string, nullable: true],
                   selected_locale: [:string, nullable: true, enum: Spree::Locales::ALL, enum_type_name: 'LocaleCode'],
                   avatar_url: [:string, nullable: true],
                   status: [:string, enum: Spree::AdminUserMethods::STATUSES, enum_type_name: 'AdminUserStatus'],
                   last_active_at: [:string, nullable: true],
                   inviter: ['Actor', nullable: true]

          attributes :email, :first_name, :last_name, :full_name, :selected_locale, :status,
                     created_at: :iso8601, updated_at: :iso8601

          attribute :last_active_at do |user|
            user.try(:last_active_at)&.iso8601
          end

          # Carries IP addresses, so sent only to the caller who asks for it.
          many :sessions,
               resource: proc { Spree.api.admin_session_serializer },
               source: ->(_params) { active_sessions },
               if: proc { expand?('sessions') }

          one :inviter,
              resource: proc { Spree.api.admin_actor_serializer },
              source: ->(params) { invited_by(params&.dig(:store)) },
              if: proc { expand?('inviter') }

          attribute :avatar_url do |user|
            image_url_for(user.avatar)
          end

          # Roles and stores say what a person can reach, so they are sent
          # only with `staff_records`: to a caller who may read staff, and to
          # the person themselves. Embedded elsewhere to say who acted, the
          # record keeps both keys, empty.
          #
          # Roles assigned to this user *for the current store*. Each store
          # gets its own role set via `Spree::RoleUser`, so this attribute is
          # scoped against `current_store` rather than returning every role
          # the user might have on other stores. Block receives `params`
          # only when Alba passes it through the `serializer_params` hash —
          # we fall back to `Spree::Current.store` if not.
          # Filtered in Ruby rather than with `for_resource`, so the staff
          # index's preloaded roles are used instead of a query per user.
          typelize({ id: [:string, comment: 'Role ID'], name: [:string, comment: 'Role name, e.g. admin'] },
                   multi: true, comment: 'Role assignments on the current store')
          attribute :roles do |user, params|
            next [] unless staff_records?

            store = params&.dig(:store) || Spree::Current.store
            roles = user.spree_roles.to_a
            roles = roles.select { |role| role.resource == store } if store
            roles.map { |role| { id: role.prefixed_id, name: role.name } }
          end

          # Every store this user holds a role on — unlike `roles`,
          # deliberately NOT scoped to the current store, so the dashboard
          # store switcher can offer all accessible stores. Read off the same
          # preloaded roles, and deduped/sorted in Ruby, so the staff index
          # spends no extra query per user.
          typelize({ id: [:string, comment: 'Store ID'], name: [:string, comment: 'Store name'], code: [:string, comment: 'Store code'] },
                   multi: true, comment: 'Stores the staff member can access through a role assignment')
          attribute :stores do |user|
            next [] unless staff_records?

            stores = user.spree_roles.filter_map { |role| role.resource if role.resource.is_a?(Spree::Store) }

            stores.uniq.sort_by(&:name).map do |store|
              { id: store.prefixed_id, name: store.name, code: store.code }
            end
          end

          # Read off the serializer: Alba hands an attribute block the record
          # alone, so a block's own `params` argument is always nil.
          def staff_records?
            params[:staff_records]
          end
        end
      end
    end
  end
end
