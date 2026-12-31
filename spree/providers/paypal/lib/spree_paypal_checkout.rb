require 'paypal_server_sdk'
require 'spree_core'
require 'spree_paypal_checkout/engine'

module SpreePaypalCheckout
  # Background queue for the gem's jobs. Defaults to Spree's default queue.
  def self.queue
    @queue ||= Spree.queues.default
  end

  # @return [Hash{String => String}]
  def self.request_headers
    @request_headers ||= {}
  end

  # @return [Hash{String => Object}]
  def self.session_data
    @session_data ||= {}
  end

  class << self
    attr_writer :queue, :request_headers, :session_data
  end
end
