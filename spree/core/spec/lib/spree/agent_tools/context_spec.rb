require 'spec_helper'

RSpec.describe Spree::AgentTools::Context do
  use_record_fixtures

  let(:store) { @default_store }
  let(:admin) { spree_admin_users(:admin) }

  # An OAuth grant lets a merchant hand an agent part of their own authority.
  # The grant has to be a ceiling: a merchant who consented to reading
  # products must not hand over everything their role happens to allow.
  describe 'a delegated grant' do
    subject(:context) do
      described_class.new(store: store, user: admin, granted_scopes: ['read_products'])
    end

    let(:unrestricted) { described_class.new(store: store, user: admin) }

    it 'narrows the permissions the user holds' do
      expect(unrestricted.permitted?('write_orders')).to be(true)
      expect(context.permitted?('write_orders')).to be(false)
      expect(context.permitted?('read_products')).to be(true)
    end

    it 'never widens them' do
      limited = described_class.new(
        store: store,
        user: Spree.admin_user_class.create!(email: 'roleless@example.com', password: 'secret123'),
        granted_scopes: Spree.permissions.catalog_keys
      )

      expect(limited.permitted?('write_orders')).to be(false)
    end

    it 'refuses a record the grant does not cover' do
      product = Spree::Product.new(
        name: 'Product 1',
        sku: 'PRODUCT-1',
        status: 'active',
        prices: [{ currency: 'USD', amount: 19.99 }],
        store: store
      )

      expect(context.can?(:show, product)).to be(true)
      # Being offered a read tool is not permission to write through it.
      expect(context.can?(:update, product)).to be(false)
    end

    it 'refuses a resource outside the granted scope entirely' do
      order = Spree::Order.new(customer: spree_customers(:jane), store: store)

      expect(unrestricted.can?(:show, order)).to be(true)
      expect(context.can?(:show, order)).to be(false)
    end

    it 'offers only the tools the grant covers' do
      expect(Spree.admin_agent_tools.available_for(context).size).
        to be < Spree.admin_agent_tools.available_for(unrestricted).size
    end
  end

  # Without a grant the caller is the user acting directly, and the ability is
  # the whole answer — this is the dashboard assistant's path.
  describe 'no grant' do
    it 'leaves the user’s own authority untouched' do
      context = described_class.new(store: store, user: admin)

      expect(context.permitted?('write_orders')).to be(true)
      expect(context.can?(:update, Spree::Product.new(
                                     name: 'Product 2',
                                     sku: 'PRODUCT-2',
                                     status: 'active',
                                     prices: [{ currency: 'USD', amount: 19.99 }],
                                     store: store
                                   ))).to be(true)
    end
  end
end
