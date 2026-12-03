require 'spec_helper'
require 'rake'

describe 'spree:brands' do
  before(:all) do
    Rake::Task.define_task(:environment)
    load Spree::Core::Engine.root.join('lib', 'tasks', 'brands.rake')
  end

  let(:store) { @default_store }

  describe 'backfill_slug_history' do
    subject(:task) { Rake::Task['spree:brands:backfill_slug_history'] }

    before { task.reenable }

    # A brand from an application's own table, which kept no slug history.
    let!(:adopted) { create(:brand, name: 'Bosch').tap { |brand| FriendlyId::Slug.where(sluggable: brand).delete_all } }
    let!(:recorded) { create(:brand, name: 'Makita') }

    it 'records the current slug of brands without one in their history' do
      expect { task.invoke }.to output(/Recorded the slug of 1 brand/).to_stdout

      expect(adopted.slugs.pluck(:slug)).to eq(['bosch'])
      expect(recorded.slugs.pluck(:slug)).to eq(['makita'])
    end

    it 'keeps the old slug finding the brand after it changes' do
      expect { task.invoke }.to output.to_stdout
      adopted.reload.update!(slug: 'bosch-tools')

      expect(store.brands.friendly.find('bosch')).to eq(adopted)
    end

    it 'skips brands already recorded when run again' do
      expect { task.invoke }.to output.to_stdout
      task.reenable

      expect { task.invoke }.to output(/Recorded the slug of 0 brand/).to_stdout
    end
  end
end
