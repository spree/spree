require 'spec_helper'

describe Spree::SetupTasks do
  subject(:registry) { described_class.new }

  let(:store) do
    Spree::Store.new(
      name: 'Other Store 1',
      code: 'other-1',
      url: 'other1.example.com',
      mail_from_address: 'no-reply@example.com',
      default_currency: 'USD',
      supported_currencies: 'USD,EUR,GBP'
    )
  end

  describe '#add' do
    it 'registers a task retrievable by key' do
      registry.add :connect_erp, position: 10, done: ->(_store) { true }

      expect(registry.find(:connect_erp).key).to eq(:connect_erp)
    end

    it 'replaces a task registered under the same key' do
      registry.add :connect_erp, position: 10, done: ->(_store) { false }
      registry.add :connect_erp, position: 20, done: ->(_store) { true }

      expect(registry.tasks.size).to eq(1)
      expect(registry.find(:connect_erp).done?(store)).to be true
    end

    it 'rejects a non-callable done:' do
      expect { registry.add :broken, position: 10, done: true }.to raise_error(ArgumentError)
    end
  end

  describe '#remove' do
    it 'deletes the task' do
      registry.add :connect_erp, position: 10, done: ->(_store) { true }
      registry.remove :connect_erp

      expect(registry.find(:connect_erp)).to be_nil
    end
  end

  describe '#tasks' do
    it 'sorts by position' do
      registry.add :second, position: 20, done: ->(_store) { true }
      registry.add :first, position: 10, done: ->(_store) { true }

      expect(registry.tasks.map(&:key)).to eq(%i[first second])
    end
  end

  describe '#for' do
    it 'filters tasks by their if: condition' do
      registry.add :always, position: 10, done: ->(_store) { true }
      registry.add :never, position: 20, done: ->(_store) { true }, if: ->(_store) { false }

      expect(registry.for(store).map(&:key)).to eq(%i[always])
    end
  end

  describe 'Definition' do
    it 'evaluates done? against the given store' do
      task = registry.add :named, position: 10, done: ->(s) { s.name == 'Ready' }

      expect(task.done?(Spree::Store.new(
                          code: 'other-2',
                          url: 'other2.example.com',
                          mail_from_address: 'no-reply@example.com',
                          default_currency: 'USD',
                          supported_currencies: 'USD,EUR,GBP',
                          name: 'Ready'
                        ))).to be true
      expect(task.done?(Spree::Store.new(
                          code: 'other-3',
                          url: 'other3.example.com',
                          mail_from_address: 'no-reply@example.com',
                          default_currency: 'USD',
                          supported_currencies: 'USD,EUR,GBP',
                          name: 'Not yet'
                        ))).to be false
    end
  end

  describe 'default registration' do
    it 'registers the seven default tasks in order on the global registry' do
      expect(Spree.store_setup_tasks.tasks.map(&:key)).to eq(
        %i[setup_business_entity setup_address setup_payment_method add_products set_customer_support_email
           setup_taxes_collection setup_storefront]
      )
    end
  end
end
