module Spree
  module Api
    module V3
      module Admin
        # Delivery zones with typed members (country / state / postal_code).
        # Members are managed atomically through the zone: `members` in the
        # payload replaces the full member set.
        class DeliveryZonesController < ResourceController
          scoped_resource :settings

          request_params :delivery_zone do |body|
            body.attribute :name, :string, required: true, on: :create, example: 'US North-East'
            body.attribute :description, :string, nullable: true
            body.attribute :delivery_profile_id, :id,
              description: 'Delivery profile this zone belongs to (`fp_...`); defaults to the store default profile.'
            body.attribute :delivery_origin_group_id, :id,
              description: 'Origin group this zone belongs to (`og_...`).'
            body.attribute :members, :array,
              as: 'DeliveryZoneMemberParams',
              description: "Replaces the zone's full member set atomically." do |member|
              member.attribute :member_type, :string, required: true, choices: Spree::DeliveryZoneMember::MEMBER_TYPES
              member.attribute :country_code, :country, example: 'US'
              member.attribute :state_code, :string,
                description: 'A subdivision code or name. Without `country_code` the country is inferred when only one country matches.'
              member.attribute :postal_code_prefix, :string
              member.attribute :postal_code_from, :string
              member.attribute :postal_code_to, :string
            end
          end

          def create
            @resource = model_class.new(zone_params)
            authorize_resource!(@resource, :create)

            sync_members(@resource) if params.key?(:members)

            if @resource.save
              render json: serialize_resource(@resource), status: :created
            else
              render_validation_error(@resource.errors)
            end
          end

          def update
            @resource.assign_attributes(zone_params)

            model_class.transaction do
              sync_members(@resource) if params.key?(:members)

              if @resource.save
                render json: serialize_resource(@resource)
              else
                render_validation_error(@resource.errors)
                raise ActiveRecord::Rollback
              end
            end
          end

          protected

          def model_class
            Spree::DeliveryZone
          end

          def serializer_class
            Spree.api.admin_delivery_zone_serializer
          end

          def permitted_params
            params.permit(*permitted_attributes)
          end

          def collection_includes
            [:members]
          end

          private

          # A zone always lives inside a profile; absent an explicit one it
          # joins the store default.
          def zone_params
            attributes = permitted_params.except(:members, :delivery_profile_id, :delivery_origin_group_id)
            if params.key?(:delivery_profile_id) && params[:delivery_profile_id].present?
              attributes[:delivery_profile] = current_store.delivery_profiles.accessible_by(current_ability, :show).find_by_prefix_id!(params[:delivery_profile_id])
            end
            if params.key?(:delivery_origin_group_id) && params[:delivery_origin_group_id].present?
              attributes[:delivery_origin_group] = current_store.delivery_origin_groups.accessible_by(current_ability, :show).find_by_prefix_id!(params[:delivery_origin_group_id])
            end
            attributes
          end

          # Brings the zone's members to what the payload asks for, touching
          # only the difference: a member the payload still names is left
          # alone, keeping its id and its history.
          def sync_members(zone)
            wanted = Array(permitted_params[:members]).map { |member| build_member(member) }
            wanted_identities = wanted.to_set { |member| identity_of(member) }

            zone.members.to_a.each do |member|
              member.destroy if wanted_identities.exclude?(identity_of(member))
            end
            zone.members.reset

            held = zone.members.to_set { |member| identity_of(member) }
            wanted.each do |member|
              zone.members.build(member.attributes) if held.exclude?(identity_of(member))
            end
          end

          # What makes two members the same place. A member carries no name of
          # its own, so this is its whole identity.
          MEMBER_IDENTITY = %w[member_type country_code state_code
                               postal_code_prefix postal_code_from postal_code_to].freeze
          private_constant :MEMBER_IDENTITY

          def identity_of(member)
            member.attributes.values_at(*MEMBER_IDENTITY)
          end

          # Members are stored as codes. A subdivision may be given by code or
          # by name, and a state member without a country has its country
          # inferred — a code alone is ambiguous ("CA" is California and
          # several other places), so an inference matching more than one
          # country is rejected rather than guessed at.
          def build_member(member)
            attributes = member.to_h.symbolize_keys
            country_code = attributes[:country_code].presence&.to_s&.upcase
            state_value = attributes[:state_code].presence

            if state_value.present?
              country_code ||= infer_country_code_for_state(state_value)
              attributes[:state_code] = Spree::IsoData.subdivision_code(country_code, state_value) if country_code
            end

            attributes[:country_code] = country_code
            Spree::DeliveryZoneMember.new(attributes)
          end

          # Returns nil when the code is ambiguous, which leaves the member
          # without a country for its presence validation to reject — better
          # than silently picking one of several matching countries.
          #
          # @return [String, nil] the only country whose subdivisions match, if exactly one does
          def infer_country_code_for_state(state_value)
            matches = Spree::IsoData.countries.map(&:alpha2).select do |iso|
              Spree::IsoData.subdivision_code(iso, state_value).present?
            end

            matches.one? ? matches.first : nil
          end
        end
      end
    end
  end
end
