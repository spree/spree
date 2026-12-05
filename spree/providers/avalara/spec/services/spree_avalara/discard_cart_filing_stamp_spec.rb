require 'spec_helper'

RSpec.describe SpreeAvalara::DiscardCartFilingStamp do
  subject(:handler) { described_class.new }

  let(:store) { create(:store) }
  # A plain double on purpose: Spree::Workflow generates its argument readers at
  # run time, so a verifying double cannot see `cart`.
  let(:workflow) { double('Spree::Carts::Complete', cart: cart) }

  it 'runs before a cart becomes an order' do
    expect(Spree.hooks.for('carts.complete.validate')).to include(an_instance_of(described_class))
  end

  context 'with a cart' do
    let(:cart) { create(:cart, store: store) }

    # The storefront writes a cart's metadata, and the order starts with it.
    it 'takes the keys a filed sale is stamped with off it' do
      cart.update_column(:metadata, { 'avalara_company_code' => 'SOMEONE-ELSE', 'avalara_transaction_id' => '5', 'gift' => 'yes' })

      handler.call(workflow)

      expect(cart.metadata).to eq('gift' => 'yes')
      expect(cart.reload.metadata).to eq('gift' => 'yes')
    end

    it 'leaves a cart without them alone' do
      cart.update_column(:metadata, { 'gift' => 'yes' })

      expect { handler.call(workflow) }.not_to(change { cart.reload.updated_at })
      expect(cart.metadata).to eq('gift' => 'yes')
    end
  end

  # Staff wrote what a draft order holds, and it may be a sale filed already.
  context 'with a draft order completed from the admin' do
    let(:cart) { create(:order, store: store) }

    it 'keeps the stamp' do
      cart.update_column(:metadata, { 'avalara_company_code' => 'EU-GMBH' })

      handler.call(workflow)

      expect(cart.reload.metadata).to eq('avalara_company_code' => 'EU-GMBH')
    end
  end
end
