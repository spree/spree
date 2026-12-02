require_relative 'request_path'

module Spree
  module Api
    module Middleware
      class RequestSizeLimit
        include RequestPath

        # `POST /files` takes a file's bytes in the request itself, so it is
        # held to the multipart upload limit instead, plus room for the other
        # form fields.
        FILE_UPLOAD_PATH = %r{\A/api/v3/(admin|seller)/files/?\z}
        MULTIPART_ENVELOPE = 64.kilobytes

        def initialize(app, limit: nil)
          @app = app
          @limit = limit
        end

        def call(env)
          return @app.call(env) unless api_request?(env)
          return call_file_upload(env) if file_upload?(env)
          return refuse(413, 'Request body too large') if length_stated?(env) && content_length_exceeded?(env)

          call_with_measured_body(env)
        end

        private

        # A file is too large to hold, so its stated length is taken, and one
        # that states none is refused. Rack reads no more of a multipart body
        # than the length it states.
        def call_file_upload(env)
          if length_stated?(env)
            content_length_exceeded?(env) ? refuse(413, 'Request body too large') : @app.call(env)
          else
            body_follows?(env) ? refuse_unread(env, 411, 'Send the file with a Content-Length header') : @app.call(env)
          end
        end

        # A stated length is the client's word. A chunked body need not state
        # one, and a server that speaks HTTP/2 may hand on more than was
        # stated, which Rack reads a form body past. So the body is read here,
        # one byte past the limit at most, and passed on with its true length,
        # the way Puma passes a chunked body.
        def call_with_measured_body(env)
          limit = max_body_size(env)
          body = read_up_to(limit + 1, env['rack.input'])
          return @app.call(env) if body.empty?
          return refuse_unread(env, 413, 'Request body too large') if body.bytesize > limit

          env['rack.input'] = StringIO.new(body)
          env['CONTENT_LENGTH'] = body.bytesize.to_s
          env.delete('HTTP_TRANSFER_ENCODING')
          @app.call(env)
        end

        # Some servers (Unicorn, Pitchfork) answer a read with whatever part
        # of a chunked body has arrived, so one read is not the whole body.
        def read_up_to(length, input)
          body = String.new(encoding: Encoding::BINARY)
          while input && body.bytesize < length
            chunk = input.read(length - body.bytesize).to_s
            break if chunk.empty?

            body << chunk.b
          end
          body
        end

        # Closing the input tells the server the rest of the body is not
        # wanted; Falcon holds the connection open otherwise.
        def refuse_unread(env, status, message)
          input = env['rack.input']
          input.close if input.respond_to?(:close)
          refuse(status, message)
        end

        def refuse(status, message)
          body = { error: { code: 'request_too_large', message: message } }
          [status, { 'Content-Type' => 'application/json' }, [body.to_json]]
        end

        def api_request?(env)
          request_path(env).start_with?('/api/v3/')
        end

        def content_length_exceeded?(env)
          content_length = env['CONTENT_LENGTH'].to_i
          content_length > max_body_size(env)
        end

        def max_body_size(env)
          return Spree::Config[:max_multipart_upload_size] + MULTIPART_ENVELOPE if file_upload?(env)

          @limit || Spree::Api::Config[:max_request_body_size]
        end

        # A Content-Length sent along with a Transfer-Encoding does not
        # describe the body, so it is not one to rely on.
        def length_stated?(env)
          env['CONTENT_LENGTH'].present? && !env.key?('HTTP_TRANSFER_ENCODING')
        end

        def body_follows?(env)
          env.key?('HTTP_TRANSFER_ENCODING') || !env['rack.input']&.read(1).to_s.empty?
        end

        def file_upload?(env)
          env['REQUEST_METHOD'] == 'POST' && FILE_UPLOAD_PATH.match?(request_path(env))
        end
      end
    end
  end
end
