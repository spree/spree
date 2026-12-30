require 'vcr'
require 'webmock/rspec'

WebMock.disable_net_connect!(net_http_connect_on_start: true, allow_localhost: true)

# Cassettes are recorded against a Stripe test account and are never
# hand-authored. record: :none makes an unmatched request fail instead of
# reaching Stripe. To record, delete the cassette and run with
# VCR_RECORD_MODE=new_episodes and STRIPE_TAX_API_KEY set.
VCR.configure do |c|
  c.allow_http_connections_when_no_cassette = false
  c.cassette_library_dir = File.join(SpreeStripeTax::Engine.root, 'spec', 'vcr')
  c.hook_into :webmock
  c.ignore_localhost = true
  c.configure_rspec_metadata!
  c.default_cassette_options = { record: ENV.fetch('VCR_RECORD_MODE', 'none').to_sym }

  c.filter_sensitive_data('<STRIPE_TAX_API_KEY>') { ENV['STRIPE_TAX_API_KEY'] }
  c.filter_sensitive_data('<STRIPE_AUTHORIZATION>') do |interaction|
    interaction.request.headers['Authorization']&.first
  end

  # A rejected key comes back quoted, sometimes only in part. The placeholder
  # has to stay valid inside JSON. Addresses stay: they are the fixture
  # addresses the example sent, and the cassette is matched without the body.
  c.before_record do |interaction|
    interaction.request.body = interaction.request.body.to_s.gsub(/\b[rs]k_(?:test|live)_[A-Za-z0-9]+/, '<STRIPE_TAX_API_KEY>')
    interaction.response.body = interaction.response.body.to_s.gsub(/\b[rs]k_(?:test|live)_[A-Za-z0-9*]+/, '<STRIPE_TAX_API_KEY>')
  end
end
