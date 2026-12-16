module Spree
  module Api
    module OpenAPI
      # The `operationId` of every operation in core's API reference that
      # declares none: the path's fixed segments, then the controller action.
      #
      #   GET   /api/v3/store/products                → products_list
      #   PATCH /api/v3/admin/orders/{id}/cancel      → orders_cancel
      #   POST  /api/v3/admin/orders/{order_id}/items → orders_items_create
      #
      # Built from the route, never the summary, so rewording a summary keeps
      # the id. Only an id a spec declares names an agent tool: a generated
      # one is told apart by being what {generate} returns for its route
      # (see {Spree::Api::AgentOperations}).
      module OperationIds
        PREFIX = %r{\A/api/v3(?:/(?:store|admin|seller))?(?=/|\z)}
        CRUD_ACTIONS = { 'index' => 'list', 'show' => 'get', 'create' => 'create', 'update' => 'update', 'destroy' => 'delete' }.freeze
        HTTP_VERBS = %w[get post put patch delete].freeze

        module_function

        # @param path [String] the OpenAPI path template
        # @param action [String, Symbol] the controller action its route reaches
        # @return [String]
        def generate(path, action)
          action = action.to_s
          segments = path.sub(PREFIX, '').split('/').reject { |segment| segment.empty? || segment.start_with?('{') }
          segments.pop if !CRUD_ACTIONS.key?(action) && segments.last == action

          (segments + [CRUD_ACTIONS.fetch(action, action)]).join('_').tr('-', '_')
        end

        # Gives every operation of a document an id, after its summary.
        # Raises when an operation's route cannot be found, when a declared
        # id is the one that would be generated (it would no longer name an
        # agent tool), or when two operations end up with one id.
        #
        # @param document [Hash] an rswag document, before it is written
        # @param routes [ActionDispatch::Routing::RouteSet]
        # @return [void]
        def fill!(document, routes: Rails.application.routes)
          document[:paths]&.each do |path, operations|
            operations.keys.each do |verb|
              next unless HTTP_VERBS.include?(verb.to_s)

              operations[verb] = with_id(operations[verb], verb.to_s, path, routes)
            end
          end

          duplicated = operation_ids(document).tally.select { |_id, count| count > 1 }.keys
          raise "Two operations share the operationId #{duplicated.to_sentence}; declare one with `operationId`" if duplicated.any?
        end

        def with_id(operation, verb, path, routes)
          route = routes.recognize_path(path.gsub(/\{[^}]+\}/, 'x1'), method: verb)
          generated = generate(path, route[:action])
          declared = operation[:operationId] || operation['operationId']

          if declared == generated
            raise "#{verb.upcase} #{path} declares the operationId #{declared}, which is also its generated one; " \
                  'drop it, or choose another to name its agent tool'
          end
          return operation if declared

          with_id = operation.each_with_object({}) do |(key, value), result|
            result[key] = value
            result[:operationId] = generated if key.to_s == 'summary'
          end
          with_id[:operationId] ||= generated
          with_id
        end

        private_class_method :with_id

        def operation_ids(document)
          Array(document[:paths]).flat_map do |_path, operations|
            operations.filter_map do |verb, operation|
              next unless HTTP_VERBS.include?(verb.to_s)

              operation[:operationId] || operation['operationId']
            end
          end
        end
        private_class_method :operation_ids
      end
    end
  end
end
