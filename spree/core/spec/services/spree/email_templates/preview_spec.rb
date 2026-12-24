require 'spec_helper'

describe Spree::EmailTemplates::Preview do
  use_record_fixtures

  include_context 'with an editable email template'

  let(:store) { @default_store }

  it 'renders an unsaved draft with sample data, and keeps the variables it used' do
    preview = described_class.new(store: store, key: editable_key, subject: 'Hi {{ user.first_name }}',
                                  body: '<mj-section><mj-column><mj-text>Draft for {{ user.email }}</mj-text></mj-column></mj-section>')

    email = preview.call

    expect(email.subject).to eq('Hi Ann')
    expect(email.html).to include('Draft for ann@example.com', store.name)
    expect(preview.variables.keys).to include('user', 'reset_url', 'store', 'locale')
  end

  it 'shows the layout inside an email that uses it' do
    layout = File.read(Spree::Core::Engine.root.join('app/views/layouts/spree/base_mailer.liquid')).sub('{{ content_for_layout }}', 'LAYOUT DRAFT {{ content_for_layout }}')

    email = described_class.new(store: store, key: 'layouts/spree/base_mailer', body: layout).call

    expect(email.html).to include('LAYOUT DRAFT')
  end

  it 'keeps the current subject when only a body is sent' do
    email = described_class.new(store: store, key: editable_key,
                                body: '<mj-section><mj-column><mj-text>Body only</mj-text></mj-column></mj-section>').call

    expect(email.subject).to be_present
  end

  it 'previews an unsaved subject sent alone, with the current body' do
    email = described_class.new(store: store, key: editable_key, subject: 'Only the subject changed').call

    expect(email.subject).to eq('Only the subject changed')
    expect(email.html).to include(store.name)
  end

  describe 'an unsaved logo' do
    let(:blob) { ActiveStorage::Blob.create_and_upload!(io: File.open(file_fixture('icon_256x256.png')), filename: 'unsaved-logo.png') }

    it 'shows an uploaded logo the store does not have yet' do
      preview = described_class.new(store: store, key: editable_key, mailer_logo_signed_id: blob.signed_id)
      preview.call

      expect(preview.variables['store']['logo_url']).to include('unsaved-logo')
      expect(store.reload.mailer_logo).not_to be_attached
    end

    it 'serves the logo as PNG so mail clients can display it' do
      preview = described_class.new(store: store, key: editable_key, mailer_logo_signed_id: blob.signed_id)
      preview.call
      variation_key = CGI.unescape(URI.parse(preview.variables['store']['logo_url']).path.split('/')[-2])

      expect(ActiveStorage::Variation.decode(variation_key).transformations[:format]).to eq('png')
    end

    it 'shows the email without the logo once it is removed' do
      store = spree_stores(:other)
      store.mailer_logo.attach(blob)
      preview = described_class.new(store: store, key: editable_key, mailer_logo_cleared: true)
      preview.call

      expect(preview.variables['store']['logo_url']).to be_nil
      expect(store.reload.mailer_logo).to be_attached
    end

    it 'refuses a file saving the store would refuse' do
      document = ActiveStorage::Blob.create_and_upload!(io: StringIO.new('%PDF-1.4'), filename: 'logo.pdf',
                                                        content_type: 'application/pdf')

      expect { described_class.new(store: store, key: editable_key, mailer_logo_signed_id: document.signed_id).call }.
        to raise_error(ActiveRecord::RecordInvalid)
    end
  end
end
