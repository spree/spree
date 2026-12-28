require 'spec_helper'

RSpec.describe Spree::Seeds::Roles do
  subject { described_class.call }

  let(:store) { Spree::Store.default }

  before { Spree::Seeds::Stores.call }

  it 'gives a store the Owner role and the starter seller roles' do
    subject

    expect(store.seller_roles.order(:name).pluck(:name, :owner)).to eq(
      [['Catalog', false], ['Finance', false], ['Manager', false], ['Orders', false], ['Owner', true]]
    )
  end

  # Seeds run on every deploy.
  it 'adds nothing to a store that already has seller roles, even after the starter ones were deleted' do
    subject
    store.seller_roles.where(owner: false).destroy_all

    expect { described_class.call }.not_to(change { store.seller_roles.count })
  end
end
