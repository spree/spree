require 'spec_helper'

RSpec.describe Spree::ImportMailer, type: :mailer do
  use_record_fixtures

  let(:store) { @default_store }
  let(:user) { spree_admin_users(:admin) }
  let(:import) { Spree::Imports::Products.create!(store: store, user: user) }

  before do
    import.update_columns(status: 'completed')
    Spree::ImportRow.create!(import: import, row_number: 1, status: 'completed', data: '{}')
  end

  describe '#import_done' do
    subject(:mail) { described_class.import_done(import) }

    it 'renders the subject' do
      expect(mail.subject).to eq(
        I18n.t('spree.import_mailer.import_done.subject', import_number: import.number)
      )
    end

    it 'sends to the import owner' do
      expect(mail.to).to eq([user.email])
    end

    it 'includes the completed row count' do
      expect(email_body(mail)).to include(
        I18n.t('spree.import_mailer.import_done.message', completed_count: 1)
      )
    end

    context 'with failed rows' do
      before do
        Spree::ImportRow.create!(import: import, row_number: 2, status: 'failed', validation_errors: 'boom', data: '{}')
      end

      it 'calls out the failed row count' do
        expect(email_body(mail)).to include(
          I18n.t('spree.import_mailer.import_done.failed_message', failed_count: 1)
        )
      end
    end

    context 'when the dashboard provided a results_url' do
      before do
        import.update!(results_url: 'https://admin.example.com/store_abc/settings/imports')
      end

      it 'links to the wizard with the import param appended' do
        expect(email_body(mail)).to include(
          "https://admin.example.com/store_abc/settings/imports?import=#{import.prefixed_id}"
        )
      end
    end

    context 'without a results_url' do
      it 'links to the import in the dashboard' do
        allow(Spree::Stores::DashboardUrl).to receive(:call).with(store: store).and_return('https://admin.shop.com')

        expect(email_body(mail)).to include(
          "https://admin.shop.com/#{store.prefixed_id}/settings/imports?import=#{import.prefixed_id}"
        )
      end
    end
  end
end
