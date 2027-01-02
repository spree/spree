require 'spec_helper'

# Rails answers HEAD with the GET action, so a link checker, mail scanner or
# `curl -I` reaches the download action without fetching anything. Such a
# request must not spend a download or hand out the signed URL.
RSpec.describe 'Store digital link HEAD requests', type: :request do
  use_record_fixtures

  let(:store) { @default_store }
  let(:order) { spree_orders(:draft) }
  let(:line_item) { order.line_items.first }
  let(:digital_asset) do
    Spree::DigitalAsset.create!(
      attachment: attachable_fixture('thinking-cat.jpg'),
      variant: line_item.variant
    )
  end
  let!(:digital_link) { Spree::DigitalLink.create!(digital_asset: digital_asset, line_item: line_item) }
  let(:path) { "/api/v3/store/digital_links/#{digital_link.token}" }

  it 'does not count as a download and leaves the first GET to count' do
    expect { head path }.not_to(change { digital_link.reload.access_counter })

    expect(response).to have_http_status(:ok)
    expect(response.headers['Location']).to be_nil
    expect(response.body).to be_empty

    expect { get path }.to change { digital_link.reload.access_counter }.from(0).to(1)
    expect(response).to have_http_status(:found)
  end

  it 'neither asks the provider for a deliverable nor publishes a downloaded event' do
    expect_any_instance_of(Spree::DigitalAsset).not_to receive(:deliver)
    expect_any_instance_of(Spree::DigitalLink).not_to receive(:publish_event)

    head path
  end

  context 'when the store allows a single download per link' do
    before do
      store.update!(preferred_limit_digital_download_count: true, preferred_digital_asset_authorized_clicks: 1)
    end

    it 'still lets the buyer download after the link was checked' do
      head path
      get path

      expect(response).to have_http_status(:found)
      expect(digital_link.reload.access_counter).to eq(1)
    end

    it 'refuses a HEAD once the download is spent' do
      digital_link.update_column(:access_counter, 1)

      head path

      expect(response).to have_http_status(:forbidden)
      expect(digital_link.reload.access_counter).to eq(1)
    end
  end

  context 'when the order was placed without payment' do
    before { order.update_columns(payment_status: 'none', total: 10) }

    it 'refuses without spending a download' do
      expect { head path }.not_to(change { digital_link.reload.access_counter })

      expect(response).to have_http_status(:forbidden)
    end
  end
end
