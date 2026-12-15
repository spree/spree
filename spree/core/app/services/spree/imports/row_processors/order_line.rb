module Spree
  module Imports
    module RowProcessors
      # One line of a historical order. Its rows are only ever written together,
      # by Spree::Imports::GroupProcessors::Order; this class gives each row its
      # mapped attributes, the same way every row processor does.
      class OrderLine < Base
        def process!
          raise NotImplementedError, 'Order lines are written a whole order at a time'
        end
      end
    end
  end
end
