module Spree
  module Emails
    # Keeps an email's secret values (see Spree::Emails::Secret) out of Liquid
    # for one render. Each goes in as a random placeholder, so no filter, tag
    # or attribute a template writes can reach the value itself, and comes
    # back only where the finished email may carry it:
    #
    # - the whole address of a link, `<a href="{{ reset_url }}">`
    # - text the reader sees, `{{ gift_card.code }}`, set apart from the text
    #   around it so a mail client cannot link it as part of another address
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
      # Elements that start a new line of text, the ones Spree::Emails::TextConverter
      # breaks on. Text runs on across every other element, so a mail client
      # may read both sides of one as a single address.
      BREAKS = (Spree::Emails::TextConverter::BLOCK_ELEMENTS + %w[td th br]).freeze
      # Stands in for text a style may hide, which never sets a secret apart.
      UNSEEN = "\u0001".freeze
      CSS_COMMENT = %r{/\*.*?\*/}m
      # What may come before a secret in text: nothing, a space, or an
      # opening bracket after a space, as in "Reset (https://…)".
      BEFORE = /(?:\A|[\s\u00A0]|(?:\A|[\s\u00A0])\()\z/
      # What may come after it: nothing or a space, after at most a few
      # closing brackets, quotes and punctuation marks, as in "(https://…)."
      AFTER = /\A[)\]"'”’».,!?;:]{0,3}(?:[\s\u00A0]|\z)/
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
        refuse_base(document) if linked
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

      # The plain-text part is generated from the email's HTML, where
      # dropped images and hidden text no longer stand between a secret and
      # the text around it, so each placeholder in it is checked again.
      #
      # @param text [String] the plain-text part generated from the HTML before {#reveal}
      # @return [String] the text with each placeholder replaced by its value
      # @raise [Misused] when one runs into the text around it
      def reveal_generated_text(text)
        return text if @values.empty?

        refuse_joined_placeholders(text)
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

      # Text a secret sits in must set it apart, or a mail client links
      # `https://evil.example/?u={{ reset_url }}` as one address. Text is
      # read as the client shows it: running on across inline tags and
      # broken only by a block. Any element can be hidden by a style, so
      # only text and line breaks of the elements the secret sits in count
      # as setting it apart. The page title is never linked.
      def reveal_text_nodes(document)
        stream = +''
        segments = []
        read_text(document.root, stream, segments)

        shown = segments.select { |node, _start| node.text? && placeholder?(node.content) }
        shown.each do |node, start|
          unless node.parent&.name == 'title'
            around = node.ancestors.to_a
            refuse_joined_placeholders(node.content, start) { |from, to| seen(stream, segments, around, from, to) }
          end
          node.content = swap(node.content)
        end
        shown.any?
      end

      # Collects the email's text in reading order, with where each text
      # node and each block's line break starts in it.
      def read_text(node, stream, segments)
        node.children.each do |child|
          if child.text?
            segments << [child, stream.bytesize]
            stream << child.content
          elsif child.element? && HIDDEN_TEXT_ELEMENTS.exclude?(child.name)
            line_break(child, stream, segments)
            read_text(child, stream, segments)
            line_break(child, stream, segments)
          end
        end
      end

      def line_break(element, stream, segments)
        return unless BREAKS.include?(element.name)

        segments << [element, stream.bytesize]
        stream << "\n"
      end

      # The text between two byte offsets of the stream, with what comes
      # from outside the elements `around` a secret replaced by UNSEEN.
      def seen(stream, segments, around, from, to)
        index = [(segments.bsearch_index { |_node, start| start > from } || segments.size) - 1, 0].max
        text = +''
        while index < segments.size && segments[index].last < to
          node, start = segments[index]
          finish = segments[index + 1]&.last || stream.bytesize
          piece = stream.byteslice([start, from].max...[finish, to].min).scrub
          owner = node.text? ? node.parent : node
          text << (around.include?(owner) ? piece : UNSEEN * piece.length)
          index += 1
        end
        text
      end

      # Checks each placeholder in `part`, which starts `offset` bytes into
      # the text `read` returns slices of. Offsets are in bytes, and only a
      # few characters either side are read, so a long email with many
      # secrets is checked in linear time.
      def refuse_joined_placeholders(part, offset = 0, &read)
        read ||= ->(from, to) { part.byteslice(from...to).scrub }
        part.scan(pattern) do |placeholder|
          start, finish = Regexp.last_match.byteoffset(0).map { |position| position + offset }
          before = read.call([start - 8, 0].max, start)
          after = read.call(finish, finish + 16)
          next if before.match?(BEFORE) && after.match?(AFTER)

          raise Misused, "#{@names[placeholder]} must be set apart from the text around it, so it cannot be read as part of another address."
        end
      end

      # A stylesheet can match a link by its address, a character at a time,
      # and load a different background image for each match; a font limited
      # to one character is loaded only when the text holds it. With a
      # secret in the email, its styles may not do either or use escapes
      # that could spell them, and load nothing from other sites.
      def refuse_readers(document, linked:)
        readers = linked ? LINK_READERS : TEXT_READERS
        stylesheets = document.xpath('//*[local-name()="style"]').map(&:content)
        imports = stylesheets.flat_map { |css| css.scan(IMPORT).flatten }
        links = document.xpath('//*[local-name()="link"]').filter_map { |link| link['href'].to_s }
        return if stylesheets.none? { |css| css.gsub(CSS_COMMENT, '').match?(readers) } &&
                  (imports + links).all? { |url| url.start_with?(TRUSTED_STYLESHEET_PREFIX) }

        raise Misused, 'An email with a private link or code cannot have styles that read link addresses or text, ' \
                       'or load stylesheets from other sites.'
      end

      # A `<base>` would turn a relative value, such as a code, into an
      # address on whatever host it names.
      def refuse_base(document)
        return unless document.at_xpath('//*[local-name()="base"][@href]')

        raise Misused, 'An email with a private link cannot set a base address for its links.'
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
                       'or text the customer reads, set apart from the text around it.'
      end

      def names_of(placeholders)
        placeholders.map { |placeholder| @names[placeholder] }.compact.uniq.join(', ')
      end
    end
  end
end
