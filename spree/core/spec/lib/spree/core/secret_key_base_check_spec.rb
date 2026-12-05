require 'spec_helper'

RSpec.describe Spree::Core::SecretKeyBaseCheck do
  describe '.verify!' do
    it 'accepts a randomly generated secret' do
      expect { described_class.verify!(SecureRandom.hex(64)) }.not_to raise_error
      expect { described_class.verify!(SecureRandom.alphanumeric(described_class::MINIMUM_LENGTH)) }.not_to raise_error
    end

    it 'refuses the example values Spree has published' do
      %w[
        change-me-generate-with-bin-rails-secret
        change-me-to-a-real-secret
        generate-with-openssl-rand-hex-64
        openapi-example-secret-key-base
      ].each do |example|
        expect { described_class.verify!(example) }.to raise_error(described_class::InsecureSecretKeyBase, /example value/)
      end
    end

    it 'refuses other placeholders, however long' do
      ['CHANGEME' * 10, 'replace_me_with_a_long_random_string_please', 'your-secret-key-base-goes-here-123456', 'x' * 128].each do |placeholder|
        expect { described_class.verify!(placeholder) }.to raise_error(described_class::InsecureSecretKeyBase, /example value/)
      end
    end

    it 'refuses a secret too short to be random' do
      expect { described_class.verify!(SecureRandom.alphanumeric(described_class::MINIMUM_LENGTH - 1)) }.
        to raise_error(described_class::InsecureSecretKeyBase, /shorter than 30 characters/)
    end
  end

  describe '.run!' do
    let(:application) { instance_double(Rails::Application, secret_key_base: 'change-me-to-a-real-secret') }

    it 'leaves development and test alone' do
      expect { described_class.run!(application) }.not_to raise_error
    end

    it 'refuses to boot any deployed environment' do
      %w[production staging].each do |environment|
        allow(Rails).to receive(:env).and_return(ActiveSupport::EnvironmentInquirer.new(environment))

        expect { described_class.run!(application) }.to raise_error(described_class::InsecureSecretKeyBase)
      end
    end
  end
end
