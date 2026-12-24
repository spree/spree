module AdyenHelpers
  CHECKOUT_URL = 'https://checkout-test.adyen.com/v72'.freeze
  MANAGEMENT_URL = 'https://management-test.adyen.com/v3'.freeze

  # A payment a session settled, carrying the PSP reference settlement records.
  def adyen_session_payment(gateway:, status: 'pending', psp_reference: 'PSP0000000000001', amount: nil, order: nil)
    order ||= spree_orders(:draft)
    session = Spree::PaymentSessions::Adyen.create!(
      order: order,
      payment_method: gateway,
      amount: amount || order.total,
      currency: order.currency,
      external_id: "CS#{SecureRandom.hex(8).upcase}",
      external_data: { 'session_data' => 'Ab02b4c0!SESSIONDATA', 'manual_capture' => false, 'payable' => false }
    )
    Spree::Payment.create!(
      order: order,
      payment_method: gateway,
      response_code: session.external_id,
      amount: amount || order.total,
      status: status,
      source: nil,
      skip_source_requirement: true,
      metadata: psp_reference ? { 'adyen_psp_reference' => psp_reference } : {}
    )
  end

  def adyen_json(body, status: 200)
    { status: status, body: body.to_json, headers: { 'Content-Type' => 'application/json' } }
  end
end

RSpec.configure do |config|
  config.include AdyenHelpers
end
