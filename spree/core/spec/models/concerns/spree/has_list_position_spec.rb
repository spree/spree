# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::HasListPosition do
  use_record_fixtures

  it 'keeps ordering unambiguous when a join is present' do
    store = spree_stores(:other)
    first = Spree::Collection.create!(store: store, name: 'First', permalink: 'first-sale')
    Spree::Collection.create!(store: store, name: 'Second', permalink: 'second-sale')

    first.insert_at(2)

    ordered = store.collections.ordered.ransack(permalink_cont: 'sale').result
    expect(ordered.pluck(:name)).to eq(%w[Second First])
  end
end
