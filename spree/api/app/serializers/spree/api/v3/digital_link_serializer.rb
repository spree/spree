module Spree
  module Api
    module V3
      class DigitalLinkSerializer < BaseSerializer
        typelize access_counter: :number, filename: :string, content_type: :string,
                 download_url: :string, expires_at: [:string, nullable: true],
                 authorizable: :boolean, expired: :boolean, access_limit_exceeded: :boolean,
                 revoked: :boolean

        attributes :access_counter, :filename, :content_type

        attribute :download_url do |digital_link|
          Spree::Api::DigitalLinkUrls.download_path(digital_link)
        end

        attribute :expires_at do |digital_link|
          digital_link.expires_at&.iso8601
        end

        attribute :authorizable, &:authorizable?

        attribute :expired, &:expired?

        attribute :access_limit_exceeded, &:access_limit_exceeded?

        attribute :revoked, &:revoked?
      end
    end
  end
end
