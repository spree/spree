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
      # Stands in for what a style may hide or show, which never sets a secret apart.
      UNSEEN = "\u0001".freeze
      # Styles that may run a block into the text beside it, or paint text of
      # their own: any `display` but one that always starts a block (so
      # `initial` or `var(--d)` count too), and any `float`, `position`,
      # `content` or `all`.
      MOVES_TEXT = /
        (?<![-\w])
        (?:display\s*:\s*+(?!(?:block|flex|grid|table|list-item|flow-root|none)\s*(?:!\s*important\s*)?(?:[;}"']|\z))
          |float\s*:|position\s*:|content\s*:|all\s*:)
      /ix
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
      TEXT_READERS = Regexp.union(/unicode-range|\\/i, MOVES_TEXT)
      LINK_READERS = /href|unicode-range|\\/i
      # Outlook's conditional comments. Markup another client shows too,
      # `<!--[if !mso]><!-->…<!--<![endif]-->`, and markup only some
      # versions of Outlook show, `<!--[if mso]>…<![endif]-->`.
      CONDITIONAL = /<!--\[if[^\]]*\]>/i
      SHOWN_CONDITIONAL = /<!--\[if[^\]]*\]><!-->(.*?)<!--<!\[endif\]-->/im
      HIDDEN_CONDITIONAL = /<!--\[if[^\]]*\]>(.*?)<!\[endif\]-->/im
      CONDITIONAL_MARKER = /<!--\[if[^\]]*\]>(?:<!-->)?|(?:<!--)?<!\[endif\]-->/i
      # Opening conditional comments one level at a time, deeper ones need further passes.
      MAX_CONDITIONAL_DEPTH = 20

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
        views = [document]
        views += outlook_views(html).map { |view| parse(view) } if html.match?(CONDITIONAL)
        found = views.map { |view| [secret_links(view), shown_text(view)] }
        refuse_unsafe_pages(views, linked: found.any? { |links, _| links.any? }, shown: found.any? { |_, shown| shown.any? })

        links, shown = found.first
        reveal_links(links)
        shown.each { |node| node.content = swap(node.content) }

        document.to_html.tap { |result| refuse_leftovers(result) }
      end

      # Plain text (the subject, a hand-written text part) cannot load
      # anything, but a mail client still links addresses in it.
      #
      # @param text [String]
      # @return [String]
      # @raise [Misused] when a filter changed a placeholder or one runs into the text around it
      def reveal_text(text)
        return text if @values.empty?

        refuse_changed(text)
        refuse_joined_placeholders(text)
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

      # Outlook reads what its conditional comments hold as markup, so the
      # email is also checked with every comment opened: once keeping the
      # markup other clients show, so what Outlook may show together is
      # checked together, and once without it, so what Outlook may hide is
      # checked missing. No condition is read.
      def outlook_views(html)
        [true, false].map do |keep_shown|
          view = html
          MAX_CONDITIONAL_DEPTH.times do
            opened = view.gsub(SHOWN_CONDITIONAL) { keep_shown ? Regexp.last_match(1) : '' }.
                     gsub(HIDDEN_CONDITIONAL) { Regexp.last_match(1) }
            break if opened == view

            view = opened
          end
          view.gsub(CONDITIONAL_MARKER, '')
        end
      end

      def secret_links(document)
        document.xpath('//*[local-name()="a"][@href]').select { |link| @values.key?(link['href']) }
      end

      # A secret in any view of the email makes every view's base address
      # and styles matter, wherever each sits.
      def refuse_unsafe_pages(views, linked:, shown:)
        views.each do |view|
          refuse_base(view) if linked
          refuse_readers(view, linked: linked, shown: shown) if linked || shown
        end
      end

      def reveal_links(links)
        links.each do |link|
          link['href'] = @values.fetch(link['href'])
          # A ping is a request the client makes on click, naming the link's address.
          link.remove_attribute('ping')
        end
      end

      # Text a secret sits in must set it apart, or a mail client links
      # `https://evil.example/?u={{ reset_url }}` as one address. Any other
      # element can be hidden, moved or shown by a style or a mail client
      # (an image's alt text, Outlook's conditional comments), so only the
      # text of the elements the secret sits in, and the line breaks of
      # those that are blocks, count as setting it apart.
      def shown_text(document)
        stream = +''
        segments = []
        read_text(document.root, stream, segments)

        shown = segments.select { |node, _start| node.text? && placeholder?(node.content) }
        shown.each do |node, start|
          around = node.ancestors.to_a
          refuse_joined_placeholders(node.content, start) do |from, to|
            [seen_before(stream, segments, around, from), seen_after(stream, segments, around, to)]
          end
        end
        shown.map(&:first)
      end

      # Collects the email's text in reading order, with where each node
      # starts in it: text as it is, a block's edges as line breaks, and
      # every other element's edges, comments and unread elements as UNSEEN.
      def read_text(node, stream, segments)
        node.children.each do |child|
          if child.text?
            segments << [child, stream.bytesize]
            stream << child.content
          elsif child.element? && HIDDEN_TEXT_ELEMENTS.exclude?(child.name)
            edge(child, stream, segments)
            read_text(child, stream, segments)
            edge(child, stream, segments)
          else
            segments << [child, stream.bytesize]
            stream << UNSEEN
          end
        end
      end

      def edge(element, stream, segments)
        segments << [element, stream.bytesize]
        stream << (break?(element) ? "\n" : UNSEEN)
      end

      # The page title, where the subject goes, is a line of its own.
      def break?(element)
        BREAKS.include?(element.name) || (element.name == 'title' && element.parent&.name == 'head')
      end

      # The text a reader sees before a byte offset of the stream, read back
      # until it holds `count` characters or the stream starts. The edges of
      # the inline elements `around` a secret read as nothing, so however
      # many of them there are, the text past them is still read.
      def seen_before(stream, segments, around, position, count = 8)
        index = (segments.bsearch_index { |_node, start| start >= position } || segments.size) - 1
        text = +''
        while index >= 0 && text.length < count
          node, start = segments[index]
          finish = [segments[index + 1]&.last || stream.bytesize, position].min
          text.prepend(seen_piece(node, stream.byteslice([start, finish - (count * 4)].max...finish).scrub, around))
          index -= 1
        end
        text
      end

      # The text a reader sees after a byte offset, read on until it holds
      # `count` characters or the stream ends.
      def seen_after(stream, segments, around, position, count = 16)
        index = [(segments.bsearch_index { |_node, start| start > position } || segments.size) - 1, 0].max
        text = +''
        while index < segments.size && text.length < count
          node, start = segments[index]
          from = [start, position].max
          finish = [segments[index + 1]&.last || stream.bytesize, from + (count * 4)].min
          text << seen_piece(node, stream.byteslice(from...finish).scrub, around)
          index += 1
        end
        text
      end

      # How a piece of the stream may set a secret apart: the edges of an
      # inline element `around` it read as nothing, a block's edges as a
      # line break unless its style runs it inline, and anything outside the
      # elements `around` it as UNSEEN.

      def seen_piece(node, piece, around)
        return piece if node.text? && around.include?(node.parent)
        return UNSEEN * piece.length unless node.element? && around.include?(node)
        return '' unless break?(node)

        moves_text?(node['style'].to_s) ? UNSEEN : piece
      end

      # Read both as written and without comments, so neither a comment
      # inside a property nor one opened inside a quoted value hides it.
      def moves_text?(css, pattern = MOVES_TEXT)
        css.match?(pattern) || css.gsub(CSS_COMMENT, '').match?(pattern)
      end

      # Checks each placeholder in `part`, which starts `offset` bytes into
      # the text `beside` reads the text before and after a placeholder of.
      # Offsets are in bytes, and only a few characters either side are
      # read, so a long email with many secrets is checked in linear time.
      def refuse_joined_placeholders(part, offset = 0, &beside)
        beside ||= ->(from, to) { [part.byteslice([from - 8, 0].max...from).scrub, part.byteslice(to, 16).scrub] }
        part.scan(pattern) do |placeholder|
          start, finish = Regexp.last_match.byteoffset(0).map { |position| position + offset }
          before, after = beside.call(start, finish)
          next if before.match?(BEFORE) && after.match?(AFTER)

          raise Misused, "#{@names[placeholder]} must be set apart from the text around it, so it cannot be read as part of another address."
        end
      end

      # A stylesheet can match a link by its address, a character at a time,
      # and load a different background image for each match; a font limited
      # to one character is loaded only when the text holds it; a block run
      # inline joins a secret shown as text to the text beside it. With a
      # secret in the email, its styles may not do any of these or use
      # escapes that could spell them, and load nothing from other sites.
      def refuse_readers(document, linked:, shown:)
        readers = Regexp.union([(LINK_READERS if linked), (TEXT_READERS if shown)].compact)
        stylesheets = document.xpath('//*[local-name()="style"]').map(&:content)
        imports = stylesheets.flat_map { |css| css.scan(IMPORT).flatten }
        links = document.xpath('//*[local-name()="link"]').filter_map { |link| link['href'].to_s }
        escaped = shown && document.xpath('//*[@style]').any? { |element| element['style'].include?('\\') }
        return if !escaped && stylesheets.none? { |css| moves_text?(css, readers) } &&
                  (imports + links).all? { |url| url.start_with?(TRUSTED_STYLESHEET_PREFIX) }

        raise Misused, 'An email with a private link or code cannot have styles that read link addresses or text, ' \
                       'move text, or load stylesheets from other sites.'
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
