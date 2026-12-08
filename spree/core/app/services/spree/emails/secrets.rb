module Spree
  module Emails
    # Keeps an email's secret values (see Spree::Emails::Secret) out of Liquid
    # for one render. Each goes in as a random placeholder, so no filter, tag
    # or attribute a template writes can reach the value itself, and comes
    # back only where the finished email may carry it:
    #
    # - the whole address of a link, `<a href="{{ reset_url }}">`
    # - text the reader sees, `{{ gift_card.code }}`
    #
    # A placeholder left anywhere else (an image or stylesheet address, part
    # of a longer link, a hidden form field) fails the render. So does a page
    # whose styles could read a secret link's address back out with an
    # attribute selector and report it by loading an image.
    class Secrets
      class Misused < Liquid::Error; end

      # Elements whose text a mail client reads as code or form data rather than shows.
      HIDDEN_TEXT_ELEMENTS = %w[
        style script noscript template iframe object embed form textarea select option button
        svg math xmp noembed noframes plaintext
      ].freeze
      # Where the store's branding fonts load from (Spree::Emails::Branding).
      TRUSTED_STYLESHEET_PREFIX = 'https://fonts.googleapis.com/'.freeze
      IMPORT = /@import\s*(?:url\(\s*)?["']?([^"')\s;]*)/i

      def initialize
        @values = {}
        @names = {}
      end

      # @param object [Object] template variables, with Spree::Emails::Secret values anywhere inside
      # @return [Object] the same variables, each secret replaced by its placeholder
      def conceal(object, name = nil)
        case object
        when Secret then placeholder_for(object.value, name)
        when Hash then object.to_h { |key, value| [key, conceal(value, [name, key].compact.join('.'))] }
        when Array then object.map { |value| conceal(value, name) }
        else object
        end
      end

      # @param html [String] the finished email HTML
      # @return [String] the HTML with each placeholder replaced where it may be
      # @raise [Misused] when a placeholder is anywhere else
      def reveal(html)
        return html unless placeholder?(html)

        document = Nokogiri::HTML5(html)
        linked = reveal_links(document)
        reveal_text_nodes(document)
        refuse_link_readers(document) if linked

        document.to_html.tap { |result| refuse_leftovers(result) }
      end

      # Plain text (the subject, a hand-written text part) cannot load
      # anything, so every placeholder in it is the value.
      #
      # @param text [String]
      # @return [String]
      def reveal_text(text)
        return text if @values.empty?

        text.gsub(pattern) { |placeholder| @values.fetch(placeholder) }
      end

      private

      def placeholder_for(value, name)
        placeholder = "spreesecret#{SecureRandom.hex(16)}"
        @values[placeholder] = value
        @names[placeholder] = name
        placeholder
      end

      def pattern
        @pattern ||= Regexp.union(@values.keys)
      end

      def placeholder?(text)
        @values.any? && text.match?(pattern)
      end

      def reveal_links(document)
        links = document.xpath('//*[local-name()="a"][@href]').select { |link| @values.key?(link['href']) }
        links.each do |link|
          link['href'] = @values.fetch(link['href'])
          # A ping is a request the client makes on click, naming the link's address.
          link.remove_attribute('ping')
        end
        links.any?
      end

      def reveal_text_nodes(document)
        document.xpath('//text()').each do |node|
          next unless placeholder?(node.content)
          next if node.ancestors.any? { |ancestor| HIDDEN_TEXT_ELEMENTS.include?(ancestor.name) }

          node.content = reveal_text(node.content)
        end
      end

      # A stylesheet can match a link by its address, a character at a time,
      # and load a different background image for each match. With a secret
      # in a link, the email's styles may not mention link addresses or use
      # escapes that could spell one, and load nothing from other sites.
      def refuse_link_readers(document)
        stylesheets = document.xpath('//*[local-name()="style"]').map(&:content)
        imports = stylesheets.flat_map { |css| css.scan(IMPORT).flatten }
        links = document.xpath('//*[local-name()="link"]').filter_map { |link| link['href'].to_s }
        return if stylesheets.none? { |css| css.match?(/href|\\/i) } &&
                  (imports + links).all? { |url| url.start_with?(TRUSTED_STYLESHEET_PREFIX) }

        raise Misused, 'An email with a private link cannot have styles that read link addresses or load stylesheets from other sites.'
      end

      def refuse_leftovers(html)
        misused = @values.keys.select { |placeholder| html.include?(placeholder) }
        return if misused.empty?

        names = misused.map { |placeholder| @names[placeholder] }.compact.uniq.join(', ')
        raise Misused, "#{names} can only be the whole address of a link (<a href>) or text the customer reads."
      end
    end
  end
end
