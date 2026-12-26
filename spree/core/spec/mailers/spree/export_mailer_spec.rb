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

    it 'tells the user who asked for the export that it is ready', :aggregate_failures do
      expect(mail.to).to eq([user.email])
      expect(mail.subject).to eq(
        I18n.t('spree.export_mailer.export_done.subject', export_number: export.number)
      )
    end

    context 'when the creating surface provided a results_url' do
      before do
        export.update!(results_url: "http://test.com/admin/exports/#{export.id}")
      end

      it 'links to the file by name', :aggregate_failures do
        body = email_body(mail)

        expect(body).to include(export.attachment.filename.to_s)
        expect(body).to include("/admin/exports/#{export.id}")
      end
    end

    context 'without a results_url' do
      it 'renders no download button' do
        expect(email_body(mail)).not_to include(export.attachment.filename.to_s)
      end
    end
  end
end
