module Spree
  module AgentTools
    # Runs an Admin API operation for a tool, in this process.
    #
    # A tool names an operation; this is what reaches it. The request goes
    # through the whole stack — routing, authentication, the controller, the
    # serializer, the error format — so a tool reaches data the way any other
    # client does, and a guard added to the API protects agents without anyone
    # copying it here.
    #
    # Deliberately not HTTP to itself. A socket back to the same application
    # holds one web thread waiting on another, so a few concurrent tool calls
    # on a small pool deadlock the process, and it buys TLS, DNS and timeouts
    # for nothing.
    class ApiDispatch
      # What a dispatched call answers with.
      Response = Struct.new(:status, :body, :headers, :raw, keyword_init: true) do
        # What the endpoint actually sent, for an operation whose answer is a
        # file rather than a record.
        #
        # @return [String, nil]
        def content
          raw
        end

        # @return [String, nil]
        def content_type
          header('content-type')
        end

        # @return [Boolean]
        def success?
          status.between?(200, 299)
        end

        # The error the API itself rendered, in its own words. A tool repeats
        # this rather than inventing a message, so a refusal reads the same
        # however it was reached.
        #
        # @return [String, nil]
        def error_message
          return if success?

          error = body.is_a?(Hash) ? body['error'] : nil
          message = error.is_a?(Hash) ? error['message'].presence : error
          message = "The request failed (#{status})." unless message.is_a?(String)
          [message, retry_delay].compact.join(' ')
        end

        # The API's error code and the fields it named, without what it said
        # about them: a validation message can repeat the value it refused.
        #
        # @return [Hash] `error_code` and `error_fields`, when the API gave them
        def error_names
          error = body.is_a?(Hash) ? body['error'] : nil
          return {} unless error.is_a?(Hash)

          details = error['details']
          { error_code: error['code'], error_fields: (details.keys if details.is_a?(Hash)) }.compact
        end

        # @return [Hash, Array, nil]
        def data
          body.is_a?(Hash) && body.key?('data') ? body['data'] : body
        end

        # @return [Hash, nil] pagination, when the operation is a listing
        def meta
          body['meta'] if body.is_a?(Hash)
        end

        private

        # How long a throttled caller has to wait. The API says it only in a
        # header, which the model never sees.
        def retry_delay
          seconds = header('retry-after') if status == 429
          "Retry after #{seconds} seconds." if seconds.present?
        end

        def header(name)
          headers.to_h.find { |key, _| key.to_s.casecmp?(name) }&.last
        end
      end

      # Only what the Admin API reads. Anything else a client sent is the MCP
      # request's business, not the operation's.
      FORWARDED_HEADERS = %w[HTTP_AUTHORIZATION HTTP_X_SPREE_API_KEY HTTP_HOST].freeze

      # Marks a call the API-wide rate limit must not count again. A request
      # from outside cannot set it: its headers arrive as `HTTP_*`.
      RATE_LIMIT_COUNTED = 'spree.rate_limit_counted'.freeze

      # @param context [Spree::AgentTools::Context]
      def initialize(context)
        @context = context
      end

      # @param method [Symbol] :get, :post, :patch, :delete
      # @param path [String] the operation's full path, already interpolated —
      #   the resource map's paths are absolute (`/api/v3/admin/products`)
      # @param params [Hash] query parameters for a read
      # @param body [Hash, nil] the request body for a write. A value that
      #   responds to `read` makes the request multipart, which is how the
      #   upload endpoint takes bytes.
      # @return [Response]
      def call(method:, path:, params: {}, body: nil)
        env = build_env(method, path, params, body)
        env[RATE_LIMIT_COUNTED] = true if @context.next_dispatch_counted
        @context.next_dispatch_counted = false

        # `Spree::Current` is an `ActiveSupport::CurrentAttributes`, which does
        # NOT reset for a request made inside another request — the executor
        # is re-entrant. Measured on this branch before this class existed: an
        # inner call left the outer store in place and overwrote its currency.
        #
        # So the outer state is copied, cleared so the inner request resolves
        # its own from its own headers, and put back whatever happened. The
        # restore has to sit in this method's own `ensure`: wrapped in a
        # helper that yields, it ran before the executor finished unwinding
        # and the outer values were lost again.
        saved = Spree::Current.attributes.to_a
        # `RequestStore` is per-request too, and the inner request's middleware
        # clears it on the way out — leaving `RequestStore.store` nil, which
        # the store scope guard indexes into on the outer request's next
        # query. Saved unconditionally, including when it is already empty:
        # restoring an empty hash is what keeps it a hash.
        saved_request_store = defined?(RequestStore) ? RequestStore.store.to_h.dup : nil

        begin
          # Announced so an adapter can tell a server error, which the tool
          # hands back as a refusal, from a refusal the model can correct.
          ActiveSupport::Notifications.instrument('dispatch.spree_agent_tools', method: method.to_s.upcase, path: path) do |payload|
            status, headers, rack_body = Rails.application.call(env)
            payload.merge!(status: status, request_id: headers['x-request-id'] || headers['X-Request-Id'], route: route_of(env, path))
            text = read(rack_body)
            response = Response.new(status: status, headers: headers, body: parse(text), raw: text)
            payload.merge!(response.error_names) unless response.success?
            response
          end
        ensure
          # The executor flushes `ActiveSupport::ExecutionContext` as the
          # inner request unwinds, and that is where `CurrentAttributes` keeps
          # its per-thread instances — so the outer request's next read of
          # `Spree::Current` found no registry and raised inside Rails. A
          # frame has to be pushed back BEFORE the values are written, or the
          # writes land in a frame that is then replaced and read as nil.
          ActiveSupport::ExecutionContext.push if defined?(ActiveSupport::ExecutionContext)
          saved.each { |name, value| Spree::Current.public_send(:"#{name}=", value) }
          RequestStore.store = saved_request_store unless saved_request_store.nil?
        end
      end

      private

      # The pattern of the route that answered, e.g. `/api/v3/store/products/:id`,
      # so a report can name the endpoint without what the agent put in the path.
      # Only one that fits the path called: an error page the app routes to
      # rewrites the same entry.
      #
      # @return [String, nil] nil when no matching route is known
      def route_of(env, path)
        route = env['action_dispatch.route']
        return if route.nil?

        pattern = route.path.spec.to_s.delete_suffix('(.:format)')
        called = path.to_s.split('?').first.to_s.split('/')
        parts = pattern.split('/')
        pattern if parts.size == called.size && parts.zip(called).all? { |part, segment| part.start_with?(':') || part == segment }
      end

      def build_env(method, path, params, body)
        query = params.present? ? Rack::Utils.build_nested_query(stringify(params)) : nil

        env = Rack::MockRequest.env_for(
          path,
          method: method.to_s.upcase,
          params: query,
          **payload_env(body)
        ).compact

        forwarded.each { |name, value| env[name] = value }
        # What the caller's endpoint tells the calls it makes in this
        # process, copied as it is and named nowhere here. A request from
        # outside cannot set these: its headers arrive as `HTTP_*`.
        @context.rack_env.each { |name, value| env[name] = value }
        env['HTTP_ACCEPT'] = 'application/json'
        env
      end

      # JSON unless the body carries an IO, in which case the request is
      # multipart — the shape `POST /files` reads bytes from, and the only
      # way to hand it a file without a second request from outside.
      def payload_env(body)
        return {} if body.blank?

        file = body.find { |_name, value| value.respond_to?(:read) }
        return { input: JSON.generate(body), 'CONTENT_TYPE' => 'application/json' } if file.nil?

        boundary = "SpreeAgentTools#{SecureRandom.hex(16)}"
        {
          input: multipart_body(body, file, boundary),
          'CONTENT_TYPE' => "multipart/form-data; boundary=#{boundary}"
        }
      end

      # Written out rather than taken from `Rack::Test`, which is a test
      # dependency of neither gem and would be missing from a real install.
      def multipart_body(body, file, boundary)
        name, io = file
        filename = body['filename'].presence || 'file'
        content_type = body['content_type'].presence || 'application/octet-stream'

        parts = body.except(name).filter_map do |field, value|
          next if value.nil?

          "--#{boundary}\r\nContent-Disposition: form-data; name=\"#{field}\"\r\n\r\n#{value}\r\n"
        end

        parts << "--#{boundary}\r\n" \
                 "Content-Disposition: form-data; name=\"#{name}\"; filename=\"#{filename}\"\r\n" \
                 "Content-Type: #{content_type}\r\n\r\n"

        # Binary, because the bytes are: joining them into a UTF-8 string
        # raises on the first image that is not valid UTF-8.
        parts.join.dup.force_encoding(Encoding::BINARY) +
          io.read.dup.force_encoding(Encoding::BINARY) +
          "\r\n--#{boundary}--\r\n".dup.force_encoding(Encoding::BINARY)
      end

      # The credential the caller authenticated with, repeated verbatim. Never
      # an internal header that skips authentication: that would rebuild the
      # second security boundary this class exists to remove.
      def forwarded
        @context.request_headers.slice(*FORWARDED_HEADERS)
      end

      def read(rack_body)
        text = +''
        rack_body.each { |chunk| text << chunk }
        rack_body.close if rack_body.respond_to?(:close)
        text
      end

      # A download answers with the file, not a record, so a body that is not
      # JSON is not an error — it is kept as it came in {Response#content}.
      def parse(text)
        return if text.blank?

        JSON.parse(text)
      rescue JSON::ParserError
        nil
      end

      # Rack wants strings; a tool passes whatever the model sent.
      def stringify(params)
        params.to_h.deep_transform_keys(&:to_s)
      end
    end
  end
end
