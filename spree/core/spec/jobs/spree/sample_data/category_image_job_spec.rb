require 'spec_helper'

RSpec.describe Spree::SampleData::CategoryImageJob, type: :job do
  use_record_fixtures :catalog

  let(:category) { @default_store.categories.create!(name: 'Bedroom') }
  let(:url) { 'https://cdn.example.com/category-bedroom.png' }
  let(:response) do
    instance_double(Net::HTTPResponse, code: '200', body: File.binread(Spree::Core::Engine.root.join('spec/fixtures/files/icon_256x256.png')))
  end

  subject(:perform) { described_class.perform_now(category.id, 'Spree::Category', url) }

  it 'attaches the picture' do
    allow(SsrfFilter).to receive(:get).and_return(response)

    perform

    expect(category.reload.image.filename.to_s).to eq('category-bedroom.png')
  end

  it 'keeps a picture the category already has' do
    category.update!(image: attachable_fixture('thinking-cat.jpg'))
    expect(SsrfFilter).not_to receive(:get)

    expect { perform }.not_to(change { category.reload.image.blob.id })
  end

  it 'keeps a picture added while this one was downloading' do
    allow(SsrfFilter).to receive(:get) do
      Spree::Category.find(category.id).update!(image: attachable_fixture('thinking-cat.jpg'))
      response
    end

    perform

    expect(category.reload.image.filename.to_s).to eq('thinking-cat.jpg')
  end

  it 'leaves the category without a picture when it cannot be downloaded' do
    allow(SsrfFilter).to receive(:get).and_return(instance_double(Net::HTTPResponse, code: '404', body: ''))

    expect { perform }.not_to raise_error
    expect(category.reload.image).not_to be_attached
  end
end
