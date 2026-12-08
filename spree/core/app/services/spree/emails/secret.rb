module Spree
  module Emails
    # A value an email may show its reader but a template must never be able
    # to send anywhere else: a link carrying a token, a gift card code.
    #
    # A mailer wraps such a value before handing it to the renderer. Liquid
    # then only ever sees a placeholder, and the real value is put back in
    # the finished email where it is the whole address of a link or visible
    # text (see Spree::Emails::Secrets). Whoever edits the template can show
    # it to the customer but cannot put it in an image address, a stylesheet
    # or a link to another host.
    class Secret
      # @return [String]
      attr_reader :value

      # @param value [String, nil]
      # @return [Spree::Emails::Secret, nil] nil for a nil value, so `{% if %}` still reads it as missing
      def self.wrap(value)
        value.nil? ? nil : new(value)
      end

      # @param data [Hash, nil] serialized record
      # @param field [String] the field holding the secret
      # @return [Hash, nil] the data with that field wrapped
      def self.wrap_field(data, field)
        data&.merge(field => wrap(data[field]))
      end

      # @param value [#to_s]
      def initialize(value)
        @value = value.to_s
      end

      # The value as the preview lists it among the variables.
      def as_json(*)
        value
      end
    end
  end
end
