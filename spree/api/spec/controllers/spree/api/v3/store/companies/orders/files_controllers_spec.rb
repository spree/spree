require 'spec_helper'

# The files on a company's order, for a member who did not place it.
RSpec.describe 'Company order files', type: :controller do
  use_record_fixtures

  render_views

  include_context 'API v3 Store authenticated'

  let(:company) { Spree::Company.create!(name: 'Acme Corp 1', store: store) }
  let(:role) { company.admin_role }
  let(:colleague) { create_customer(email: 'colleague@example.com') }
  let(:order) { spree_orders(:placed).tap { |order| order.update_columns(company_id: company.id, customer_id: colleague.id) } }
  let(:other_order) { spree_orders(:other_placed) }
  let(:issuer) { Spree::BusinessEntity.create!(store: store, name: 'Acme Trading GmbH') }

  before do
    Spree::CompanyMembership.create!(company: company, customer: user, role: role)
    request.headers.merge!(headers)
  end

  def pdf(filename)
    { io: StringIO.new("%PDF-1.4\n%#{filename}\n%%EOF\n"), filename: filename, content_type: 'application/pdf' }
  end

  def create_invoice(order, number)
    Spree::Invoice.create!(
      order: order, store: store, issuer: issuer, kind: 'invoice', source: 'uploaded', number: number,
      issued_on: Date.current, currency: 'USD', total: 100,
      net_total: BigDecimal('81.30'), tax_total: BigDecimal('18.70'), file: pdf("#{number}.pdf")
    )
  end

  def create_document(order, label, **attributes)
    Spree::OrderDocument.create!(order: order, store: store, label: label, customer_visible: true, file: pdf('document.pdf'), **attributes)
  end

  def list(order)
    get :index, params: { company_id: company.prefixed_id, order_id: order.prefixed_id }, as: :json
  end

  def download(file, order: self.order)
    get :download, params: { company_id: company.prefixed_id, order_id: order.prefixed_id, id: file.prefixed_id }
  end

  shared_examples 'files a member reads through the company' do
    it_behaves_like 'a list without N+1 queries' do
      subject { list(order) }
    end

    it 'links each file to a download the member may make' do
      list(order)

      row = json_response['data'].find { |file| file['id'] == own_file.prefixed_id }
      expect(row['download_url']).to eq(
        "/api/v3/store/companies/#{company.prefixed_id}/orders/#{order.prefixed_id}/#{controller.controller_name}/#{own_file.prefixed_id}/download"
      )

      download(own_file)
      expect(response).to have_http_status(:ok)
      expect(response.body).to start_with('%PDF')
    end

    it "does not reach another order's file through this one" do
      download(foreign_file)

      expect(response).to have_http_status(:not_found)
    end

    it 'does not find an order outside the company' do
      list(other_order)
      expect(response).to have_http_status(:not_found)

      download(foreign_file, order: other_order)
      expect(response).to have_http_status(:not_found)
    end

    it 'needs a signed-in customer, even with the order token' do
      request.headers['Authorization'] = nil
      request.headers['x-spree-token'] = order.token

      list(order)

      expect(response).to have_http_status(:unauthorized)
    end

    context 'as a Buyer' do
      let(:role) { company.buyer_role }

      it "does not find a colleague's order" do
        list(order)
        expect(response).to have_http_status(:not_found)

        download(own_file)
        expect(response).to have_http_status(:not_found)
      end

      it 'reads those on their own order' do
        order.update_columns(customer_id: user.id)

        list(order)

        expect(json_response['data'].pluck('id')).to include(own_file.prefixed_id)
      end
    end
  end

  describe Spree::Api::V3::Store::Companies::Orders::InvoicesController do
    let!(:own_file) { create_invoice(order, 'INV-2026-0001') }
    let!(:second_file) { create_invoice(order, 'INV-2026-0002') }
    let!(:foreign_file) { create_invoice(other_order, 'INV-2026-0003') }

    it_behaves_like 'files a member reads through the company'
  end

  describe Spree::Api::V3::Store::Companies::Orders::DocumentsController do
    let!(:own_file) { create_document(order, 'Specification') }
    let!(:second_file) { create_document(order, 'Packing list') }
    let!(:foreign_file) { create_document(other_order, 'Specification') }

    it_behaves_like 'files a member reads through the company'

    it "leaves out the buyer's own uploads and what staff keep to themselves" do
      private_files = [
        create_document(order, 'Tax form', uploaded_by_customer: true, uploaded_by: colleague),
        create_document(order, 'Internal note', customer_visible: false)
      ]

      list(order)
      expect(json_response['data'].pluck('id')).to contain_exactly(own_file.prefixed_id, second_file.prefixed_id)

      private_files.each do |file|
        download(file)
        expect(response).to have_http_status(:not_found)
      end
    end

    it 'gives the buyer their own uploads' do
      order.update_columns(customer_id: user.id)
      upload = create_document(order, 'Tax form', uploaded_by_customer: true, uploaded_by: user)

      list(order)
      expect(json_response['data'].pluck('id')).to include(upload.prefixed_id)

      download(upload)
      expect(response).to have_http_status(:ok)
    end
  end
end
