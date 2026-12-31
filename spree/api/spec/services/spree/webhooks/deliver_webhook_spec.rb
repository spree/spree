# frozen_string_literal: true

require 'spec_helper'

module Spree
  module Webhooks
    describe DeliverWebhook do
      let(:store) { @default_store }
      let(:webhook_endpoint) do
        Spree::WebhookEndpoint.create!(
          name: 'Endpoint 1',
          url: 'https://example.com/webhooks/1',
          store: store
        )
      end
      let(:delivery) do
        Spree::WebhookDelivery.create!(
          event_name: 'order.created',
          payload: { event: 'order.created', data: { id: 1 } },
          webhook_endpoint: webhook_endpoint
        )
      end
      let(:secret_key) { webhook_endpoint.secret_key }

      # The Net::HTTP connections a delivery opens on its direct path.
      def capture_http_connections
        connections = []
        allow(Net::HTTP).to receive(:new).and_wrap_original do |original, *args|
          original.call(*args).tap { |http| connections << http }
        end
        connections
      end

      describe '.call' do
        context 'when the payload had credentials withheld from the log' do
          let(:delivery) do
            Spree::WebhookDelivery.create!(
              webhook_endpoint: webhook_endpoint,
              event_name: 'customer.password_reset_requested',
              payload: { 'name' => 'customer.password_reset_requested',
                         'data' => { 'email' => 'customer@example.com',
                                     'reset_token' => Spree::WebhookPayloadRedaction::REDACTION_PLACEHOLDER } }
            )
          end

          before do
            delivery.payload_secrets = { 'reset_token' => 'live-token' }
            stub_request(:post, delivery.url).to_return(status: 200, body: '{}')
          end

          it 'sends the live token to the endpoint' do
            described_class.call(delivery: delivery, secret_key: secret_key)

            expect(WebMock).to have_requested(:post, delivery.url).with { |req|
              JSON.parse(req.body)['data']['reset_token'] == 'live-token'
            }
          end

          it 'signs the body that was actually sent' do
            freeze_time do
              described_class.call(delivery: delivery, secret_key: secret_key)

              expect(WebMock).to have_requested(:post, delivery.url).with { |req|
                expected = OpenSSL::HMAC.hexdigest('SHA256', secret_key, "#{Time.current.to_i}.#{req.body}")
                req.headers['X-Spree-Webhook-Signature'] == expected
              }
            end
          end

          it 'leaves the persisted payload redacted after delivery' do
            described_class.call(delivery: delivery, secret_key: secret_key)

            expect(delivery.reload.payload['data']['reset_token']).
              to eq(Spree::WebhookPayloadRedaction::REDACTION_PLACEHOLDER)
          end

          it 'removes the live token from an answer that repeats the request' do
            stub_request(:post, delivery.url).to_return { |request| { status: 500, body: "Failed on #{request.body}" } }

            described_class.call(delivery: delivery, secret_key: secret_key)

            expect(delivery.reload.response_body).to start_with('Failed on').and include('customer@example.com')
            expect(delivery.response_body).not_to include('live-token')
          end
        end

        context 'when an old payload still holds its credential' do
          let(:delivery) do
            Spree::WebhookDelivery.create!(
              webhook_endpoint: webhook_endpoint,
              event_name: 'gift_card.issued',
              payload: { 'name' => 'gift_card.issued', 'data' => { 'code' => 'live-code', 'currency' => 'USD' } }
            )
          end

          it 'removes it from an answer that repeats the request' do
            stub_request(:post, delivery.url).to_return { |request| { status: 200, body: request.body } }

            described_class.call(delivery: delivery, secret_key: secret_key)

            expect(delivery.reload.response_body).to include('USD')
            expect(delivery.response_body).not_to include('live-code')
          end
        end

        context 'with successful response' do
          before do
            stub_request(:post, delivery.url)
              .to_return(status: 200, body: '{"status":"ok"}', headers: { 'Content-Type' => 'application/json' })
          end

          it 'marks delivery as successful' do
            described_class.call(delivery: delivery, secret_key: secret_key)

            delivery.reload
            expect(delivery.success).to be true
            expect(delivery.response_code).to eq(200)
            expect(delivery.response_body).to eq('{"status":"ok"}')
            expect(delivery.delivered_at).to be_present
            expect(delivery.execution_time).to be_present
          end

          it 'sends correct headers' do
            described_class.call(delivery: delivery, secret_key: secret_key)

            expect(WebMock).to have_requested(:post, delivery.url)
              .with(headers: {
                'Content-Type' => 'application/json',
                'User-Agent' => 'Spree-Webhooks/1.0',
                'X-Spree-Webhook-Event' => delivery.event_name
              })
          end

          it 'includes HMAC signature with timestamp in headers' do
            freeze_time do
              timestamp = Time.current.to_i
              payload_json = delivery.payload.to_json
              expected_signature = OpenSSL::HMAC.hexdigest('SHA256', secret_key, "#{timestamp}.#{payload_json}")

              described_class.call(delivery: delivery, secret_key: secret_key)

              expect(WebMock).to have_requested(:post, delivery.url)
                .with(headers: {
                  'X-Spree-Webhook-Signature' => expected_signature,
                  'X-Spree-Webhook-Timestamp' => timestamp.to_s
                })
            end
          end

          it 'sends payload as JSON body' do
            described_class.call(delivery: delivery, secret_key: secret_key)

            expect(WebMock).to have_requested(:post, delivery.url)
              .with(body: delivery.payload.to_json)
          end
        end

        context 'with 201 response' do
          before do
            stub_request(:post, delivery.url)
              .to_return(status: 201, body: '')
          end

          it 'marks delivery as successful' do
            described_class.call(delivery: delivery, secret_key: secret_key)

            delivery.reload
            expect(delivery.success).to be true
            expect(delivery.response_code).to eq(201)
          end
        end

        context 'with 4xx response' do
          before do
            stub_request(:post, delivery.url)
              .to_return(status: 404, body: 'Not Found')
          end

          it 'marks delivery as failed' do
            described_class.call(delivery: delivery, secret_key: secret_key)

            delivery.reload
            expect(delivery.success).to be false
            expect(delivery.response_code).to eq(404)
            expect(delivery.response_body).to eq('Not Found')
          end
        end

        context 'with 5xx response' do
          before do
            stub_request(:post, delivery.url)
              .to_return(status: 500, body: 'Internal Server Error')
          end

          it 'marks delivery as failed' do
            described_class.call(delivery: delivery, secret_key: secret_key)

            delivery.reload
            expect(delivery.success).to be false
            expect(delivery.response_code).to eq(500)
          end
        end

        context 'with timeout' do
          before do
            stub_request(:post, delivery.url).to_timeout
            allow(Rails.error).to receive(:report)
          end

          it 'marks delivery as failed with timeout error' do
            described_class.call(delivery: delivery, secret_key: secret_key)

            delivery.reload
            expect(delivery.success).to be false
            expect(delivery.response_code).to be_nil
            expect(delivery.error_type).to eq('timeout')
            expect(delivery.request_errors).to be_present
          end

          it 'does not report the endpoint timing out to Rails.error' do
            described_class.call(delivery: delivery, secret_key: secret_key)

            expect(Rails.error).not_to have_received(:report)
          end
        end

        context 'with connection error' do
          before do
            stub_request(:post, delivery.url).to_raise(Errno::ECONNREFUSED)
            allow(Rails.error).to receive(:report)
          end

          it 'marks delivery as failed with connection error' do
            described_class.call(delivery: delivery, secret_key: secret_key)

            delivery.reload
            expect(delivery.success).to be false
            expect(delivery.response_code).to be_nil
            expect(delivery.error_type).to eq('connection_error')
            expect(delivery.request_errors).to be_present
          end

          it 'does not report the endpoint refusing the connection to Rails.error' do
            described_class.call(delivery: delivery, secret_key: secret_key)

            expect(Rails.error).not_to have_received(:report)
          end
        end

        [
          OpenSSL::SSL::SSLError.new('SSL_read: unexpected eof while reading'),
          Errno::ECONNRESET.new('Connection reset by peer - SSL_read'),
          SocketError.new('getaddrinfo: Name or service not known'),
          EOFError.new('end of file reached')
        ].each do |error|
          context "when the endpoint fails with #{error.class}" do
            before do
              stub_request(:post, delivery.url).to_raise(error)
              allow(Rails.error).to receive(:report)
            end

            it 'records a connection error on the delivery without reporting it to Rails.error' do
              described_class.call(delivery: delivery, secret_key: secret_key)

              delivery.reload
              expect(delivery.success).to be false
              expect(delivery.error_type).to eq('connection_error')
              expect(delivery.request_errors).to eq(error.message)
              expect(Rails.error).not_to have_received(:report)
            end
          end
        end

        context 'when building the request fails inside Spree' do
          # An IOError from a header decorator is Spree's fault, not the endpoint's.
          let(:error) { IOError.new('closed stream') }

          before do
            stub_request(:post, delivery.url)
            described_class.header_decorators << ->(_headers, _delivery) { raise error }
            allow(Rails.error).to receive(:report)
          end

          after { described_class.header_decorators.clear }

          it 'records the failure and reports it to Rails.error' do
            described_class.call(delivery: delivery, secret_key: secret_key)

            delivery.reload
            expect(delivery.success).to be false
            expect(delivery.error_type).to eq('connection_error')
            expect(Rails.error).to have_received(:report).with(
              error,
              context: { webhook_delivery_id: delivery.id, url: delivery.url },
              source: 'spree.webhooks'
            )
          end
        end

        context 'when saving the response fails' do
          let(:error) { ActiveRecord::StatementInvalid.new('value too long') }

          before do
            stub_request(:post, delivery.url).to_return(status: 500, body: 'oops')
            allow(Rails.error).to receive(:report)
            # As a refused save does: the values stay assigned, unsaved.
            calls = 0
            allow(delivery).to receive(:update!).and_wrap_original do |original, *args, **kwargs|
              calls += 1
              attributes = args.first || kwargs
              if calls == 1
                delivery.assign_attributes(attributes)
                raise error
              end

              original.call(attributes)
            end
          end

          it 'reports it and saves the response without its body' do
            described_class.call(delivery: delivery, secret_key: secret_key)

            delivery.reload
            expect(delivery.response_code).to eq(500)
            expect(delivery.success).to be false
            expect(delivery.response_body).to be_nil
            expect(delivery.error_type).to be_nil
            expect(Rails.error).to have_received(:report).with(
              error,
              context: { webhook_delivery_id: delivery.id, url: delivery.url },
              source: 'spree.webhooks'
            )
          end
        end

        context 'when the save fails before the response is assigned' do
          let(:error) { ActiveRecord::ConnectionNotEstablished.new('connection lost') }

          before do
            stub_request(:post, delivery.url).to_return(status: 500, body: 'oops')
            allow(Rails.error).to receive(:report)
            calls = 0
            allow(delivery).to receive(:update!).and_wrap_original do |original, *args, **kwargs|
              calls += 1
              raise error if calls == 1

              original.call(args.first || kwargs)
            end
          end

          it 'saves the response on the second try' do
            described_class.call(delivery: delivery, secret_key: secret_key)

            delivery.reload
            expect(delivery.response_code).to eq(500)
            expect(delivery.success).to be false
            expect(delivery.delivered_at).to be_present
          end
        end

        context 'when a step after saving the response fails' do
          let(:error) { Errno::ECONNREFUSED.new('queue unreachable') }

          before do
            stub_request(:post, delivery.url).to_return(status: 500, body: 'oops')
            allow(Rails.error).to receive(:report)
            calls = 0
            allow(delivery.webhook_endpoint).to receive(:check_auto_disable!) do
              calls += 1
              raise error if calls == 1
            end
          end

          it 'reports it, keeps the saved response and runs the auto-disable check again' do
            described_class.call(delivery: delivery, secret_key: secret_key)

            expect(delivery.webhook_endpoint).to have_received(:check_auto_disable!).twice

            delivery.reload
            expect(delivery.response_code).to eq(500)
            expect(delivery.response_body).to eq('oops')
            expect(Rails.error).to have_received(:report).with(
              error,
              context: { webhook_delivery_id: delivery.id, url: delivery.url },
              source: 'spree.webhooks'
            )
          end
        end

        context 'with large response body' do
          let(:large_body) { 'x' * 15_000 }

          before do
            stub_request(:post, delivery.url)
              .to_return(status: 200, body: large_body)
          end

          it 'truncates the response body' do
            described_class.call(delivery: delivery, secret_key: secret_key)

            delivery.reload
            expect(delivery.response_body.length).to be <= 10_003 # 10_000 + '...'
          end
        end

        context 'instrumentation' do
          def capture_delivery_notifications
            events = []
            subscriber = ActiveSupport::Notifications.subscribe('deliver.spree_webhooks') do |*, payload|
              events << payload
            end
            yield
            events
          ensure
            ActiveSupport::Notifications.unsubscribe(subscriber)
          end

          it 'instruments the delivery as deliver.spree_webhooks with the response code' do
            stub_request(:post, delivery.url).to_return(status: 200, body: '{}')

            notifications = capture_delivery_notifications do
              described_class.call(delivery: delivery, secret_key: secret_key)
            end

            expect(notifications.sole).to include(
              event_name: delivery.event_name,
              url_host: URI.parse(delivery.url).host,
              response_code: 200
            )
          end

          it 'records the error type instead of a response code on timeout' do
            stub_request(:post, delivery.url).to_timeout
            allow(Rails.error).to receive(:report)

            notifications = capture_delivery_notifications do
              described_class.call(delivery: delivery, secret_key: secret_key)
            end

            expect(notifications.sole).to include(error_type: 'timeout')
            expect(notifications.sole).not_to include(:response_code)
          end
        end

        context 'header decorators' do
          after { described_class.header_decorators.clear }

          it 'lets registered decorators add outbound headers' do
            described_class.header_decorators << lambda { |headers, decorated_delivery|
              headers['traceparent'] = "00-trace-#{decorated_delivery.id}-01"
            }
            stub_request(:post, delivery.url).to_return(status: 200, body: '{}')

            described_class.call(delivery: delivery, secret_key: secret_key)

            expect(WebMock).to have_requested(:post, delivery.url).with(
              headers: { 'traceparent' => "00-trace-#{delivery.id}-01" }
            )
          end
        end

        context 'when URL resolves to private IP (SSRF)' do
          before do
            delivery
            allow(SsrfFilter).to receive(:post).and_raise(SsrfFilter::PrivateIPAddress, 'URL resolves to a blocked internal address')
            allow(Rails.error).to receive(:report)
          end

          it 'marks delivery as failed with connection error' do
            described_class.call(delivery: delivery, secret_key: secret_key)

            delivery.reload
            expect(delivery.success).to be false
            expect(delivery.error_type).to eq('connection_error')
            expect(delivery.request_errors).to include('blocked internal address')
          end

          it 'does not report the blocked address to Rails.error' do
            described_class.call(delivery: delivery, secret_key: secret_key)

            expect(Rails.error).not_to have_received(:report)
          end
        end

        context 'when SsrfFilter rejects a header Spree built' do
          before do
            delivery
            allow(SsrfFilter).to receive(:post).and_raise(SsrfFilter::CRLFInjection, 'CRLF injection in header X-Custom')
            allow(Rails.error).to receive(:report)
          end

          it 'reports it to Rails.error' do
            described_class.call(delivery: delivery, secret_key: secret_key)

            expect(Rails.error).to have_received(:report).with(
              an_instance_of(SsrfFilter::CRLFInjection),
              context: { webhook_delivery_id: delivery.id, url: delivery.url },
              source: 'spree.webhooks'
            )
          end
        end

        context 'when the endpoint host is an allowed internal host' do
          let(:webhook_endpoint) do
            Spree::WebhookEndpoint.create!(
              name: 'Endpoint 2',
              store: store,
              url: 'http://storefront.shop.svc.cluster.local/api/webhooks/spree'
            )
          end

          before do
            allow(Spree::Api::Config).to receive(:webhooks_allowed_internal_hosts).and_return(['.svc.cluster.local'])
            allow(SsrfFilter).to receive(:post)
            stub_request(:post, delivery.url).to_return(status: 200, body: '{}')
          end

          after { described_class.header_decorators.clear }

          it 'delivers directly instead of through SsrfFilter' do
            described_class.call(delivery: delivery, secret_key: secret_key)

            expect(SsrfFilter).not_to have_received(:post)
            expect(delivery.reload.success).to be true
          end

          it 'signs the body that was actually sent' do
            freeze_time do
              described_class.call(delivery: delivery, secret_key: secret_key)

              expect(WebMock).to have_requested(:post, delivery.url).with { |req|
                expected = OpenSSL::HMAC.hexdigest('SHA256', secret_key, "#{Time.current.to_i}.#{req.body}")
                req.headers['X-Spree-Webhook-Signature'] == expected
              }
            end
          end

          it 'applies registered header decorators' do
            described_class.header_decorators << ->(headers, _delivery) { headers['traceparent'] = '00-trace-01' }

            described_class.call(delivery: delivery, secret_key: secret_key)

            expect(WebMock).to have_requested(:post, delivery.url).with(headers: { 'traceparent' => '00-trace-01' })
          end

          # SsrfFilter connects without a proxy; the direct path must too, or an
          # egress proxy from the environment would carry in-cluster traffic.
          it 'ignores a proxy configured in the environment' do
            stub_const('ENV', ENV.to_h.merge('http_proxy' => 'http://proxy.example:3128').except('no_proxy', 'NO_PROXY'))
            connections = capture_http_connections

            described_class.call(delivery: delivery, secret_key: secret_key)

            expect(connections.sole.proxy?).to be false
          end
        end

        context 'when the endpoint is an allowed IPv6 address' do
          let(:webhook_endpoint) do
            Spree::WebhookEndpoint.create!(name: 'Endpoint 3', store: store, url: 'http://[::1]/api/webhooks/spree')
          end

          before do
            allow(Spree::Api::Config).to receive(:webhooks_allowed_internal_hosts).and_return(['::1'])
            stub_request(:post, delivery.url).to_return(status: 200, body: '{}')
          end

          it 'connects to the address without its URL brackets' do
            connections = capture_http_connections

            described_class.call(delivery: delivery, secret_key: secret_key)

            expect(connections.sole.address).to eq('::1')
          end
        end

        context 'when other internal hosts are allowed but not this one' do
          before do
            delivery
            allow(Spree::Api::Config).to receive(:webhooks_allowed_internal_hosts).and_return(['.svc.cluster.local'])
            allow(SsrfFilter).to receive(:post).and_raise(SsrfFilter::PrivateIPAddress, 'URL resolves to a blocked internal address')
            allow(Rails.error).to receive(:report)
          end

          it 'still delivers through SsrfFilter' do
            described_class.call(delivery: delivery, secret_key: secret_key)

            expect(SsrfFilter).to have_received(:post)
            expect(delivery.reload.error_type).to eq('connection_error')
          end
        end
      end
    end
  end
end
