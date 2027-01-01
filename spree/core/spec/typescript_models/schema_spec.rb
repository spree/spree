require 'spec_helper'
require_relative 'schema'

RSpec.describe TypescriptModels::Schema do
  let(:path) { File.expand_path("../../../../#{described_class::PATH}", __dir__) }

  it 'matches the committed JSON the TypeScript models are checked against' do
    skip 'packages are not checked out' unless Dir.exist?(File.dirname(path))
    # Some tables have other columns and indexes there, such as `code_key` of commission rates.
    skip 'the models read PostgreSQL, not MySQL' if Spree.mysql?

    File.write(path, described_class.new.render) if ENV['UPDATE_TYPESCRIPT_MODELS']

    committed = File.read(path)
    # MySQL has no partial indexes, so its schema carries no conditions to compare.
    committed.gsub!(/,\n\s*"where": "(?:[^"\\]|\\.)*"/, '') unless Spree::Base.connection.supports_partial_index?

    expect(committed).to eq(described_class.new.render),
                         'Regenerate it, then update packages/server/src to match: ' \
                         'UPDATE_TYPESCRIPT_MODELS=1 pnpm test:rspec core spec/typescript_models/schema_spec.rb'
  end
end
