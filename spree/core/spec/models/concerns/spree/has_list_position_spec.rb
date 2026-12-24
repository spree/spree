# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::HasListPosition do
  use_record_fixtures

  it 'orders by position then id' do
    store = spree_stores(:other)
    first = create_market(countries: [Spree::Country.by_iso('FR')], store: store, name: 'First')
    second = create_market(countries: [Spree::Country.by_iso('DE')], store: store, name: 'Second')
    third = create_market(countries: [Spree::Country.by_iso('IT')], store: store, name: 'Third')

    third.insert_at(1)
    first.insert_at(2)

    ordered = store.markets.ordered.where(id: [first.id, second.id, third.id])
    expect(ordered.pluck(:name)).to eq(%w[Third First Second])
  end

  it 'keeps ordering unambiguous when a join is present' do
    store = spree_stores(:other)
    first = Spree::Collection.create!(store: store, name: 'First', permalink: 'first-sale')
    Spree::Collection.create!(store: store, name: 'Second', permalink: 'second-sale')

    first.insert_at(2)

    ordered = store.collections.ordered.ransack(permalink_cont: 'sale').result
    expect(ordered.pluck(:name)).to eq(%w[Second First])
  end
end
