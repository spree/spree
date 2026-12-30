require_relative 'preview_data'

module Spree
  # Preview Spree API key security emails at /rails/mailers/spree/api_key
  class ApiKeyPreview < ActionMailer::Preview
    include Spree::PreviewData::LocaleParam

    def secret_key_created
      key = example_key
      Spree::ApiKeyMailer.secret_key_created(key.store, Spree::ApiKeyMailer.notice_for(key), Spree::PreviewData.admin_user)
    end

    def server_side_key_created
      key = example_server_side_key
      Spree::ApiKeyMailer.server_side_key_created(key.store, Spree::ApiKeyMailer.notice_for(key), Spree::PreviewData.admin_user)
    end

    def server_side_key_enabled
      key = example_server_side_key.tap { |k| k.changed_by = Spree::PreviewData.admin_user }
      Spree::ApiKeyMailer.server_side_key_enabled(key.store, Spree::ApiKeyMailer.notice_for(key), Spree::PreviewData.admin_user)
    end

    private

    # Unsaved, so opening the preview never mints a credential.
    def example_key(**attributes)
      Spree::ApiKey.new(
        store: Spree::PreviewData.store(locale),
        name: 'Warehouse integration',
        key_type: 'secret',
        token_prefix: 'sk_8Hd2kQpZ',
        scopes: %w[read_orders write_products],
        created_by: Spree::PreviewData.admin_user,
        created_by_ip_address: '203.0.113.42',
        created_at: Time.current,
        **attributes
      )
    end

    # Publishable keys have no token prefix.
    def example_server_side_key
      example_key(name: 'Storefront', key_type: 'publishable', token_prefix: nil, scopes: [], server_side: true)
    end
  end
end
