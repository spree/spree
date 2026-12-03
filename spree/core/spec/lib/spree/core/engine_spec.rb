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

    it 'registers the validator on the returns and exchanges create hooks, without duplicating it when run again' do
      2.times { initializer.run(Rails.application) }

      expect(Spree.hooks.for('returns.create.validate').map(&:class)).to eq([Spree::Returns::EligibilityValidator])
      expect(Spree.hooks.for('exchanges.create.validate').map(&:class)).to eq([Spree::Returns::EligibilityValidator])
    end
  end

  describe "'spree.deprecated_aliases.skip_eager_load' initializer" do
    it 'keeps every deprecated alias file out of eager loading, so booting does not warn' do
      paths = described_class::DEPRECATED_ALIAS_FILES.map { |path| described_class.root.join(path).to_s }

      expect(paths).to all(satisfy { |path| File.exist?(path) })
      expect(Rails.autoloaders.main.send(:eager_load_exclusions)).to include(*paths)
    end
  end

  describe '.shadowing_files' do
    let(:base) { Pathname(Dir.mktmpdir) }
    let(:app_models) { base.join('app/models') }
    let(:spree_root) { base.join('gems/spree_core') }
    let(:spree_models) { spree_root.join('app/models') }
    let(:dirs) { [app_models.to_s, spree_models.to_s] }

    before { FileUtils.mkdir_p(spree_models.join('spree')) && FileUtils.touch(spree_models.join('spree/brand.rb')) }

    after { FileUtils.remove_entry(base) }

    it "names an application file that replaces Spree's" do
      FileUtils.mkdir_p(app_models.join('spree'))
      FileUtils.touch(app_models.join('spree/brand.rb'))

      expect(described_class.shadowing_files(dirs, [spree_root.to_s])).
        to eq(spree_models.join('spree/brand.rb').to_s => app_models.join('spree/brand.rb').to_s)
    end

    it 'is empty when only Spree has the file' do
      expect(described_class.shadowing_files(dirs, [spree_root.to_s])).to eq({})
    end

    it 'finds nothing in a booted Spree application' do
      expect(described_class.shadowing_files).to eq({})
    end
  end

  describe '.warn_shadowed_files' do
    it 'runs once the application has booted' do
      expect(described_class.initializers.map(&:name)).to include('spree.core.warn_shadowed_files')
    end

    it 'names each replaced file at boot' do
      allow(described_class).to receive(:shadowing_files).and_return('/gems/spree/brand.rb' => '/app/models/spree/brand.rb')

      expect { described_class.warn_shadowed_files }.
        to output(%r{/app/models/spree/brand\.rb replaces Spree's own /gems/spree/brand\.rb}).to_stderr
    end
  end
end
