require 'spec_helper'

module Spree
  describe StockLocations::StockLevels::CreateJob, :job do
    let!(:stock_location) { create_stock_location(name: 'Location 1') }

    it 'enqueues the creation of the stock location stock levels' do
      expect { described_class.perform_later(stock_location) }.to(
        have_enqueued_job.on_queue(Spree.queues.stock_location_stock_levels)
      )
    end
  end
end
