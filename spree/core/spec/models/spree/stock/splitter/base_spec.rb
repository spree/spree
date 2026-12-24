require 'spec_helper'

module Spree
  module Stock
    module Splitter
      describe Base, type: :model do
        let(:splitter1) { described_class.new(packer) }
        let(:splitter2) { described_class.new(packer, splitter1) }

        let(:packer) { Packer.new(Spree::StockLocation.new(name: 'Warehouse'), []) }

        let(:packages) { [] }

        describe 'continues to splitter chain' do
          after { splitter2.split(packages) }

          it { expect(splitter1).to receive(:split).with(packages) }
        end
      end
    end
  end
end
