require 'spec_helper'

RSpec.describe Spree::Core::Engine do
  describe "'spree.returns.register_eligibility_validator' initializer" do
    let(:initializer) { described_class.instance.initializers.find { |i| i.name == 'spree.returns.register_eligibility_validator' } }
    let(:boot_order) { Rails.application.initializers.tsort_each.to_a }

    before do
      Spree.hooks.unregister('returns.create.validate', 'Spree::Returns::EligibilityValidator')
      Spree.hooks.unregister('exchanges.create.validate', 'Spree::Returns::EligibilityValidator')
    end

    after { initializer.run(Rails.application) }

    # A store swaps the default rule by unregistering it in its own
    # config/initializers file, which only sticks if core registered first.
    it 'runs before the application loads its config/initializers' do
      application_initializers = boot_order.index do |i|
        i.name == :load_config_initializers && i.context_class == Rails.application.class
      end

      expect(boot_order.index { |i| i.name == initializer.name }).to be < application_initializers
    end

    it 'registers the validators on the returns and exchanges create hooks, without duplicating them when run again' do
      2.times { initializer.run(Rails.application) }

      validators = [
        Spree::Returns::EligibilityValidator,
        Spree::Returns::DigitalContentValidator,
        Spree::Returns::ReturnableValidator
      ]
      expect(Spree.hooks.for('returns.create.validate').map(&:class)).to match_array(validators)
      expect(Spree.hooks.for('exchanges.create.validate').map(&:class)).to match_array(validators)
    end
  end

  describe "'spree.deprecated_aliases.skip_eager_load' initializer" do
    it 'keeps every deprecated alias file out of eager loading, so booting does not warn' do
      paths = described_class::DEPRECATED_ALIAS_FILES.map { |path| described_class.root.join(path).to_s }

      expect(paths).to all(satisfy { |path| File.exist?(path) })
      expect(Rails.autoloaders.main.send(:eager_load_exclusions)).to include(*paths)
    end
  end

  describe '.warn_without_public_host' do
    let(:routes) { Rails.application.routes }
    let!(:url_options) { routes.default_url_options.dup }

    before do
      allow(Rails.env).to receive(:local?).and_return(false)
      allow(Rails.logger).to receive(:warn)
    end

    after { routes.default_url_options = url_options }

    it 'warns outside development and test when no public host is set' do
      routes.default_url_options = {}

      described_class.warn_without_public_host

      expect(Rails.logger).to have_received(:warn).with(/SPREE_HOST is not set/)
    end

    it 'stays quiet when a public host is set' do
      routes.default_url_options = { host: 'store.example.com' }

      described_class.warn_without_public_host

      expect(Rails.logger).not_to have_received(:warn)
    end
  end
end
