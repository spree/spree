module Spree
  module Emails
    # Keeps an email's secret values (see Spree::Emails::Secret) out of Liquid
    # for one render. Each goes in as a random placeholder, so no filter, tag
    # or attribute a template writes can reach the value itself, and comes
    # back only where the finished email may carry it:
    #
    # - the whole address of a link, `<a href="{{ reset_url }}">`
    # - text the reader sees, `{{ gift_card.code }}`, set apart from the text
    #   before it so a mail client cannot link it as part of another address
    #
    # A placeholder left anywhere else (an image or stylesheet address, part
    # of a longer link, a hidden form field) or changed by a filter fails the
    # render. So does a page whose styles could read a secret back out, with
    # an attribute selector or a font loaded per character, and report it by
    # loading a file.
    class Secrets
      class Misused < Liquid::Error; end

      MARKER = 'spreesecret'.freeze
      # Elements whose text a mail client reads as code or form data rather than shows.
      HIDDEN_TEXT_ELEMENTS = %w[
        style script noscript template iframe object embed form textarea select option button
        svg math xmp noembed noframes plaintext
      ].freeze
      # Elements that do not break a line of text, so a mail client may link across them.
      INLINE_ELEMENTS = %w[a abbr b bdi bdo cite code data dfn em font i kbd mark q s samp small span strong sub sup time u var wbr].freeze
      # Text a secret may follow without a mail client reading both as one address.
      TEXT_BOUNDARY = /(?<![^\s\u00A0(\[<>"':“«‘])/
      # Where the store's branding fonts load from (Spree::Emails::Branding).
      TRUSTED_STYLESHEET_PREFIX = 'https://fonts.googleapis.com/'.freeze
      IMPORT = /@import\s*(?:url\(\s*)?["']?([^"')\s;]*)/i
      TEXT_READERS = /unicode-range|\\/i
      LINK_READERS = /href|unicode-range|\\/i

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
        return html if @values.empty?

        refuse_changed(html)
        return html unless placeholder?(html)

        document = parse(html)
        linked = reveal_links(document)
        shown = reveal_text_nodes(document)
        refuse_readers(document, linked: linked) if linked || shown

        document.to_html.tap { |result| refuse_leftovers(result) }
      end

      # Plain text (the subject, a hand-written text part) cannot load
      # anything, so every placeholder in it is the value.
      #
      # @param text [String]
      # @return [String]
      # @raise [Misused] when a filter changed a placeholder
      def reveal_text(text)
        return text if @values.empty?

        refuse_changed(text)
        swap(text)
      end

      private

      def placeholder_for(value, name)
        placeholder = "#{MARKER}#{SecureRandom.hex(16)}"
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

      def swap(text, only: pattern)
        text.gsub(only) { |placeholder| @values.fetch(placeholder) }
      end

      def parse(html)
        Nokogiri::HTML5(html)
      rescue ArgumentError => e
        raise Misused, "An email with a private link or code could not be checked: #{e.message}."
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

      # The page title is never linked; any other text must set the secret
      # apart, or `https://evil.example/?u={{ reset_url }}` reads as one
      # address. Text runs on across inline tags (`?u=<span></span>{{ … }}`)
      # and stops at a block, so the character before a secret is read in
      # that order.
      def reveal_text_nodes(document)
        @shown = false
        walk_text(document.root, +"\n")
        @shown
      end

      def walk_text(node, before)
        node.children.each do |child|
          if child.text?
            reveal_text_node(child, before)
            before.replace(child.content[-1] || before)
          elsif child.element?
            next if HIDDEN_TEXT_ELEMENTS.include?(child.name)

            before.replace("\n") unless INLINE_ELEMENTS.include?(child.name)
            walk_text(child, before)
            before.replace("\n") unless INLINE_ELEMENTS.include?(child.name)
          end
        end
      end

      def reveal_text_node(node, before)
        return unless placeholder?(node.content)

        @shown = true
        bounded = node.parent&.name == 'title' ? pattern : /#{TEXT_BOUNDARY}(?:#{pattern})/
        node.content = swap("#{before}#{node.content}", only: bounded)[before.length..]
      end

      # A stylesheet can match a link by its address, a character at a time,
      # and load a different background image for each match; a font limited
      # to one character is loaded only when the text holds it. With a secret
      # in the email, its styles may not do either or use escapes that could
      # spell them, and load nothing from other sites.
      def refuse_readers(document, linked:)
        readers = linked ? LINK_READERS : TEXT_READERS
        stylesheets = document.xpath('//*[local-name()="style"]').map(&:content)
        imports = stylesheets.flat_map { |css| css.scan(IMPORT).flatten }
        links = document.xpath('//*[local-name()="link"]').filter_map { |link| link['href'].to_s }
        return if stylesheets.none? { |css| css.match?(readers) } &&
                  (imports + links).all? { |url| url.start_with?(TRUSTED_STYLESHEET_PREFIX) }

        raise Misused, 'An email with a private link or code cannot have styles that read link addresses or text, ' \
                       'or load stylesheets from other sites.'
      end

      # A filter such as `upcase` or `truncate` leaves a placeholder that no
      # longer matches, which would otherwise reach the customer as is.
      def refuse_changed(text)
        rest = text.gsub(pattern, '')
        return unless rest.match?(/#{MARKER}/io)

        changed = @values.keys.select { |placeholder| rest.downcase.include?(placeholder) }
        changed = @values.keys if changed.empty?
        raise Misused, "#{names_of(changed)} cannot be changed by a filter. " \
                       'Use it as the whole address of a link (<a href>) or text the customer reads.'
      end

      def refuse_leftovers(html)
        misused = @values.keys.select { |placeholder| html.include?(placeholder) }
        return if misused.empty?

        raise Misused, "#{names_of(misused)} can only be the whole address of a link (<a href>) " \
                       'or text the customer reads, set apart from the text before it.'
      end

      def names_of(placeholders)
        placeholders.map { |placeholder| @names[placeholder] }.compact.uniq.join(', ')
      end
    end
  end
end
