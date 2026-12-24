require 'spec_helper'

module Spree
  describe StockLocations::StockLevels::CreateJob, :job do
    let!(:stock_location) do
      Spree::StockLocation.create!(
        name: 'Location 1',
        country_code: 'US',
        state_code: 'NY',
        active: true,
        backorderable_default: true,
        propagate_all_variants: false
      )
    end

    it 'enqueues the creation of the stock location stock levels' do
      expect { described_class.perform_later(stock_location) }.to(
        have_enqueued_job.on_queue(Spree.queues.stock_location_stock_levels)
      )
    end
  end
end
