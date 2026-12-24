require 'spec_helper'

RSpec.describe Spree::ExportMailer, type: :mailer do
  use_record_fixtures

  let(:store) { @default_store }
  let(:user) { spree_admin_users(:admin) }
  let(:export) { Spree::Exports::Products.create!(format: 'csv', store: store, user: user) }

  before do
    export.generate
    export.reload
  end

  describe '#export_done' do
    subject(:mail) { described_class.export_done(export) }

    it 'renders the subject' do
      expect(mail.subject).to eq(
        I18n.t('spree.export_mailer.export_done.subject', export_number: export.number)
      )
    end

    it 'sends to the correct recipient' do
      expect(mail.to).to eq([user.email])
    end

    context 'when the creating surface provided a results_url' do
      before do
        export.update!(results_url: "http://test.com/admin/exports/#{export.id}")
      end

      it 'includes export attachment filename' do
        expect(email_body(mail)).to include(export.attachment.filename.to_s)
      end

      it 'includes the download link in the body' do
        expect(email_body(mail)).to include("/admin/exports/#{export.id}")
      end
    end

    context 'without a results_url' do
      it 'renders no download button' do
        expect(email_body(mail)).not_to include(export.attachment.filename.to_s)
      end
    end
  end
end
