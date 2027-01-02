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
      before { export.update!(results_url: 'https://admin.example.com/store_abc/products?page=2&export=exp_old') }

      it 'links to that page with this export named in the URL', :aggregate_failures do
        body = CGI.unescapeHTML(email_body(mail))

        expect(body).to include(export.attachment.filename.to_s)
        expect(body).to include("https://admin.example.com/store_abc/products?page=2&export=#{export.prefixed_id}")
      end
    end

    # As when an agent asked for the export over MCP.
    context 'without a results_url' do
      it 'links to the dashboard', :aggregate_failures do
        allow(Spree::Stores::DashboardUrl).to receive(:call).with(store: store).and_return('https://admin.shop.com')
        body = email_body(mail)

        expect(body).to include(export.attachment.filename.to_s)
        expect(body).to include("https://admin.shop.com/#{store.prefixed_id}?export=#{export.prefixed_id}")
      end

      it "links a seller's export to the seller panel" do
        seller = spree_sellers(:northwind)
        export.update!(seller: seller)
        allow(Spree::Sellers::PanelUrl).to receive(:call).with(store: store).and_return('https://sellers.shop.com')

        expect(email_body(mail)).to include(
          "https://sellers.shop.com/#{seller.prefixed_id}?export=#{export.prefixed_id}"
        )
      end
    end
  end
end
