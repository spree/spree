module SpreePaypalCheckout
  # +http_callback+ is the SDK's own extension point: the core builds the
  # request, hands it to {#on_before_request}, and only then sends it, so the
  # headers are still open at that point. An argument the gem leaves unset is
  # dropped before the merge, so nothing here is overwritten and nothing is
  # sent twice.
  class RequestHeaders < CoreLibrary::HttpCallback
    # @param http_request [CoreLibrary::HttpRequest] the request about to be sent
    # @return [void]
    def on_before_request(http_request)
      SpreePaypalCheckout.request_headers.each do |name, value|
        http_request.headers[name] = value
      end
    end

    # @return [void]
    def on_after_response(http_response); end
  end
end
