module Spree
  module ServiceModule
    module Callable
      def call(*args, **kwargs)
        new.call(*args, **kwargs).tap do |result|
          return yield(result) if block_given?
        end
      end
    end

    class MethodNotImplemented < StandardError; end
    class WrongDataPassed < StandardError; end
    class NonCallablePassedToRun < StandardError; end
    class IncompatibleParamsPassed < StandardError; end

    Result = Struct.new(:success, :value, :error) do
      def success?
        success
      end

      def failure?
        !success
      end
    end

    ResultError = Struct.new(:value) do
      def to_s
        return value.full_messages.join(', ') if value&.respond_to?(:full_messages)
        # A failure carrying a code beside its message (`failure(cart, code:,
        # message:)`) reads as the message, not as the hash it travels in.
        return value[:message].to_s if value.is_a?(Hash) && value.key?(:message)

        value.to_s
      end

      # The machine-readable reason a failure named, when it named one, so a
      # caller can answer an outage differently from a refusal.
      #
      # @return [String, nil]
      def code
        value[:code]&.to_s if value.is_a?(Hash)
      end

      def to_h
        return value.messages if value&.respond_to?(:messages)

        {}
      end
    end

    module Base
      def self.prepended(base)
        class << base
          prepend Callable
        end
      end

      def call(input = nil)
        input ||= {}
        @_passed_input = Result.new(true, input)
        result = if input.is_a?(Hash)
                   super(**input)
                 else
                   super(input)
                 end
        @_passed_input = result if result.is_a? Result
        enforce_data_format
        @_passed_input
      end

      private

      def run(callable)
        enforce_data_format
        return unless @_passed_input.success?

        if callable.instance_of? Symbol
          unless respond_to?(callable, true)
            raise MethodNotImplemented, "You didn't implement #{callable} method. Implement it before calling this class"
          end

          callable = method(callable)
        end

        unless callable.respond_to?(:call)
          raise NonCallablePassedToRun, 'You can pass only symbol with method name or instance of callable class to run method'
        end

        begin
          @_passed_input = callable.call(**@_passed_input.value)
        rescue ArgumentError => e
          if e.message.include? 'missing'
            raise IncompatibleParamsPassed, "You didn't pass #{e.message} to callable '#{callable.name}'"
          else
            raise IncompatibleParamsPassed, "You passed #{e.message} to callable '#{callable.name}'"
          end
        end
      end

      # Rewrites the pipeline seed in place — used by kwarg-rename bridges so
      # every subsequent step sees the canonical keys.
      def rewrite_input!(remove: [], **merge)
        @_passed_input = Result.new(true, @_passed_input.value.except(*remove).merge(merge))
      end

      def success(value)
        Result.new(true, value, nil)
      end

      def failure(value, error = nil)
        error = value.errors if error.nil? && value.respond_to?(:errors)
        Result.new(false, value, ResultError.new(error))
      end

      def enforce_data_format
        raise WrongDataPassed, "You didn't use `success` or `failure` method to return value from method." unless @_passed_input.instance_of? Result
      end
    end
  end
end
