require 'rails/engine'

require_relative 'dependencies'
require_relative 'configuration'
require_relative 'reference_document'
require_relative 'admin_document'
require_relative 'agent_write_schemas'
require_relative 'agent_resource_map'
require_relative 'agent_membership_map'
require_relative 'openapi/operation_ids'
require_relative 'agent_operations'
require_relative 'oauth'

module Spree
  module Api
    class Engine < Rails::Engine
      isolate_namespace Spree
      engine_name 'spree_api'

      # Typelizer 0.13+ ties two things to TYPELIZER: recording the serializers'
      # `typelize` declarations, and generating types on a development server's
      # first request. The rswag specs build the OpenAPI schemas from those
      # declarations, so tests record them; an app's server must never generate,
      # or it would write Spree's SDK types into the installed gem.
      # `rake typelizer:generate` sets TYPELIZER=true itself. Set before
      # Typelizer reads it when configuring its DSL.
      initializer 'spree.api.typelizer', before: 'typelizer.configure_dsl' do
        ENV['TYPELIZER'] ||= Rails.env.test? ? 'true' : 'false'
      end

      initializer 'spree.api.environment', before: :load_config_initializers do |_app|
        Spree::Api::Config = Spree::Api::Configuration.new
        Spree::Api::Dependencies = Spree::Api::ApiDependencies.new
      end

      # Applied from the engine so an installation gets a correct, locked-down
      # authorization server by adding the gem.
      #
      # Before host initializers, not after: `Doorkeeper.configure` replaces
      # the whole configuration, so running later would silently discard a
      # host's own `config/initializers/doorkeeper.rb`. This way the host's
      # file wins, which is what "configure it yourself" has to mean.
      initializer 'spree.api.oauth', before: :load_config_initializers do |_app|
        Spree::Api::Oauth.configure!

        # The Admin API as a whole, for an app that works across it rather
        # than through one endpoint. A token naming this audience is accepted
        # on every admin controller; one naming a narrower resource — the MCP
        # endpoint, say — is not, so a token taken from an MCP client cannot
        # be replayed against the rest of the API.
        Spree::Api::Oauth.register_resource(:admin, '/api/v3/admin')

        # A customer's own account, for a shopping agent they sign in to.
        # Neither resource accepts a token issued for the other.
        Spree::Api::Oauth.register_resource(:store, '/api/v3/store')
      end

      # Hosts and extensions register permission scopes after the
      # configuration above, some of them after this hook too, so Doorkeeper
      # is pointed at the live catalog rather than handed a copy. The issuer
      # waits for the host's URL options.
      config.after_initialize do
        Spree::Api::Oauth.refresh_scopes!
        Spree::Api::Oauth.assign_default_issuer!
        Spree::Api::Oauth.warn_about_invalid_additional_origins!
      end

      initializer 'spree.api.request_size_limit' do |app|
        require_relative 'middleware/request_size_limit'
        app.middleware.insert_before Rack::Runtime, Spree::Api::Middleware::RequestSizeLimit
      end

      # Spree 6 serves API v3 only. Clients written for Spree 4 and 5 still
      # call v1 and v2, so those paths answer 410 Gone and name the replacement
      # (Spree::Api::RemovedVersionsController).
      #
      # Drawn as the last route of the host application, not inside the Spree
      # engine: the engine is mounted first, so a route there would answer
      # before the application's own /api/v1 or /api/v2 routes, or another
      # engine that still serves them, got the request.
      #
      # Drawn under each path Spree is mounted at, which is where its API v1
      # and v2 answered, and not at all in an application that never mounts it.
      # A mount limited to a host or subdomain limits this route the same way.
      initializer 'spree.api.removed_versions' do |app|
        app.routes.append do
          mounts = Spree::Api.mount_routes(app).map { |route| [route.path.spec.to_s, route.constraints.except(:request_method)] }

          mounts.uniq.each do |mount_path, mount_constraints|
            scope path: mount_path, constraints: mount_constraints do
              match 'api/:removed_version(/*path)', to: 'spree/api/removed_versions#show', via: :all, format: false,
                                                    defaults: { format: 'json' }, constraints: { removed_version: /v[12]/ }
            end
          end
        end
      end

      # Outside ShowExceptions, so an unknown API path's 404 carries it too.
      initializer 'spree.api.no_index' do |app|
        require_relative 'middleware/no_index'
        app.middleware.insert_before Rack::Runtime, Spree::Api::Middleware::NoIndex
      end

      # The resources agents may read and write are derived from the admin
      # controllers themselves (see Spree::Api::AgentResourceMap). Marked
      # stale on every reload rather than rebuilt: deriving it eager-loads the
      # application, and doing that on each file save would turn Spree's
      # development reload from lazy into fully eager for everyone, whether or
      # not they run an agent client. The first caller pays instead.
      config.to_prepare do
        Spree::Api::AgentResourceMap.stale!
        Spree::Api::AgentOperations.stale!
      end

      # Add API event subscribers
      config.after_initialize do
        Spree.subscribers.push(Spree::WebhookEventSubscriber, Spree::AgentOrderWebhookSubscriber)
      end

      # Runs after initializers so an explicitly assigned preference — which
      # wins over the environment — is never rejected for a stale env var.
      config.after_initialize do
        Spree::Api::Configuration.validate_env!(Spree::Api::Config)
      end

      # Warn in production if no dedicated JWT secret key is configured
      config.after_initialize do
        next unless Rails.env.production?

        if Spree::Api::Config[:jwt_secret_key].blank? &&
           Rails.application.credentials.jwt_secret_key.blank? &&
           ENV['JWT_SECRET_KEY'].blank?
          Rails.logger.warn(
            '[Spree] No dedicated JWT secret key configured. Falling back to Rails.application.secret_key_base. ' \
            'Set Spree::Api::Config[:jwt_secret_key], Rails credentials jwt_secret_key, or ENV["JWT_SECRET_KEY"] ' \
            'for improved security.'
          )
        end
      end

      def self.root
        @root ||= Pathname.new(File.expand_path('../../..', __dir__))
      end
    end
  end
end
