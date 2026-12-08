require 'spec_helper'

RSpec.describe Spree::RemovedApis do
  def hint_error(&block)
    block.call
    raise 'expected an error'
  rescue NameError => e
    e
  end

  def hint_for(&block)
    block.call
    raise 'expected an error'
  rescue NameError => e
    e.detailed_message
  end

  it 'names the replacement for a removed instance method' do
    message = hint_for { Spree::Order.new.next }

    expect(message).to include('Spree 6.0 removed Spree::Order#next.')
    expect(message).to include('carts_complete_workflow')
    expect(message).to include(described_class::UPGRADE_GUIDES.fetch('6.0'))
    expect(message).to include(described_class::REFERENCE)
  end

  it 'names the replacement for a removed class method' do
    expect(hint_for { Spree::Order.checkout_flow }).to include('Spree::Checkout::Registry.add_requirement')
  end

  it 'names the replacement for a removed class method called on a relation' do
    message = hint_for { Spree::Product.all.with_option('color') }

    expect(message).to include('Spree 6.0 removed Spree::Product.with_option. Use with_option_value(option, value).')
  end

  # The brand was a "Brands" taxon in Spree 5; in Spree 6 it is a product custom field.
  it 'points the old brand and category readers to their replacements' do
    product = Spree::Product.new
    line_item = Spree::LineItem.new

    expect(hint_for { product.brand_name }).to include('Spree 6.0 removed Spree::Product#brand_name.', "get_custom_field('custom.brand')")
    expect(hint_for { product.brand_taxon }).to include('Spree 6.0 removed Spree::Product#brand_taxon.')
    expect(hint_for { product.brand }).to include('Spree 6.0 removed Spree::Product#brand.')
    expect(hint_for { line_item.brand }).to include('Spree 6.0 removed Spree::LineItem#brand.', 'line_item.product.get_custom_field')
    expect(hint_for { product.category }).to include('Spree 6.0 removed Spree::Product#category.', 'product.categories')
    expect(hint_for { line_item.category }).to include('Spree 6.0 removed Spree::LineItem#category.', 'line_item.product.categories')
  end

  it 'names the replacement for a removed constant' do
    expect(hint_for { Spree::ReturnAuthorization }).to include('Spree 6.0 removed Spree::ReturnAuthorization.')
  end

  # Decorators and extensions written for Spree 4 and 5 open these classes.
  it 'names the replacement for a class of the removed Rails admin, storefront or auth gem' do
    expect(hint_for { Spree::Admin::BaseController }).to include('Spree 6.0 removed Spree::Admin.', 'React Admin Dashboard')
    expect(hint_for { Spree::StoreController }).to include('Spree 6.0 removed Spree::StoreController.', '/api/v3/store')
    expect(hint_for { Spree::BaseController }).to include('Spree::Api::V3::Store::ResourceController')
    expect(hint_for { Spree::Auth::Engine }).to include('Spree.customer_class')
  end

  # `module Spree; module Admin` in an old decorator defines the namespace, so
  # the missing class is reported inside it.
  it 'names the removed namespace when a decorator has reopened it' do
    stub_const('Spree::Admin', Module.new)

    expect(hint_for { Spree::Admin::ProductsController }).to include('Spree 6.0 removed Spree::Admin.', 'React Admin Dashboard')
    expect(hint_for { Spree::Admin::OrdersHelper }).to include('Spree 6.0 removed Spree::Admin.')
  end

  it 'names the replacement for a receiverless call, as in a decorator' do
    order = Spree::Order.new

    expect(hint_for { order.instance_eval { adjustments } }).to include('Spree 6.0 removed Spree::Order#adjustments.')
  end

  it 'does not mistake a missing nested constant for a removed top-level one' do
    stub_const('Spree::Reporting::Example', Module.new)

    message = hint_for { Spree::Reporting::Example::Report }

    expect(message).not_to include('Spree 6.0 removed')
  end

  it 'has an upgrade guide for every release' do
    expect(described_class::REMOVED.keys - described_class::UPGRADE_GUIDES.keys).to be_empty
  end

  it 'matches subclasses of the class a method was removed from' do
    subclass = Class.new(Spree::Variant)

    expect(hint_for { subclass.new.price }).to include('price_in(currency).amount')
  end

  it 'leaves other errors alone' do
    message = hint_for { Spree::Order.new.not_a_spree_method }

    expect(message).not_to include('Spree 6.0 removed')
  end

  it 'leaves the error class, message and respond_to? unchanged' do
    variant = Spree::Variant.new

    expect { variant.price }.to raise_error(NoMethodError) { |error| expect(error.message).not_to include('Spree 6.0') }
    expect(variant.respond_to?(:price)).to be(false)
    expect(variant.try(:price)).to be_nil
  end

  it 'logs the hint when Rails reports the error, since the Rails log prints only #message' do
    allow(Rails.logger).to receive(:warn)
    error = hint_error { Spree::Order.new.next }

    Rails.error.report(error)

    expect(Rails.logger).to have_received(:warn).with(a_string_including('Spree 6.0 removed Spree::Order#next.'))
  end

  it 'keeps the documentation page in sync' do
    doc_path = File.expand_path('../../../../../docs/developer/upgrades/removed-apis.mdx', __dir__)
    skip 'docs are not checked out' unless File.exist?(doc_path)

    File.write(doc_path, described_class.to_mdx) if ENV['UPDATE_DOCS']

    expect(File.read(doc_path)).to eq(described_class.to_mdx),
                                   'Regenerate it: UPDATE_DOCS=1 pnpm test:rspec core spec/lib/spree/removed_apis_spec.rb'
  end

  it 'keeps replacements safe to render in an MDX table' do
    replacements = described_class::REMOVED.values.flat_map(&:values)

    expect(replacements.grep(/[{}<>|]/)).to be_empty
  end

  it 'never hints at a name that still exists' do
    still_defined = described_class::REMOVED.values.flat_map(&:keys).select do |key|
      if (match = key.match(/\A(?<owner>[\w:]+)#(?<name>.+)\z/))
        owner = match[:owner].safe_constantize
        next false unless owner

        owner.method_defined?(match[:name]) || owner.private_method_defined?(match[:name]) ||
          (owner < ActiveRecord::Base && owner.attribute_names.include?(match[:name].delete_suffix('=')))
      elsif (match = key.match(/\A(?<owner>[\w:]+)\.(?<name>.+)\z/))
        match[:owner].safe_constantize&.respond_to?(match[:name], true)
      else
        begin
          Object.const_get(key)
          true
        rescue NameError
          false
        end
      end
    end

    expect(still_defined).to be_empty
  end
end
