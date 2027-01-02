module SpreeAvalara
  class BaseJob < Spree::BaseJob
    queue_as { SpreeAvalara.queue }
  end
end
