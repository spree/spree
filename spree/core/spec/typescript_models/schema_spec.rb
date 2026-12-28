require 'spec_helper'
require_relative 'schema'

RSpec.describe TypescriptModels::Schema do
  let(:path) { File.expand_path("../../../../#{described_class::PATH}", __dir__) }

  it 'matches the committed JSON the TypeScript models are checked against' do
    skip 'packages are not checked out' unless Dir.exist?(File.dirname(path))

    File.write(path, described_class.new.render) if ENV['UPDATE_TYPESCRIPT_MODELS']

    expect(File.read(path)).to eq(described_class.new.render),
                               'Regenerate it, then update packages/server/src/db to match: ' \
                               'UPDATE_TYPESCRIPT_MODELS=1 pnpm test:rspec core spec/typescript_models/schema_spec.rb'
  end
end
