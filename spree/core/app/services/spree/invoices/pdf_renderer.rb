require 'receipts'

module Spree
  module Invoices
    # Draws a `Spree::Invoices::Document` as an A4 PDF. Swap it through
    # `Spree::Dependencies.invoice_renderer` to change the layout or the
    # engine; a replacement takes the document and answers `#render` with the
    # PDF's bytes.
    class PdfRenderer
      # The document holds text the font has no glyphs for. Raised rather
      # than printing blanks: an issued invoice can never be corrected.
      class UnsupportedText < StandardError; end

      # The TrueType font to draw with, as `{ normal: path, bold: path }`.
      # Nil uses the bundled one, which covers Latin, Greek and Cyrillic; set
      # one that covers your buyers' scripts to invoice in Arabic, Chinese or
      # Japanese.
      class_attribute :font

      # @param document [Spree::Invoices::Document]
      def initialize(document)
        @document = document
      end

      # @return [String] the PDF
      # @raise [UnsupportedText]
      def render
        I18n.with_locale(@document.locale) { Layout.new(@document, font: font).render }
      end

      class Layout < Receipts::Base
        MUTED = '6b7280'.freeze
        RULE = 'e5e7eb'.freeze
        LOGO_HEIGHT = 40
        LOGO_MAX_WIDTH = 160

        def initialize(document, font: nil)
          @document = document
          super({ page_size: 'A4', title: document.title.presence || label("kinds.#{document.kind}"), font: font }.compact)
        end

        # Replaces the gem's receipt layout with an invoice's: a line table
        # with VAT columns and a summary per rate.
        def generate_from(_attributes)
          ensure_printable
          render_logo
          text "#{title} #{doc.number}", style: :bold, size: 16
          render_details
          render_parties
          render_lines
          render_tax_summary
          render_notes
          render_footer
        end

        private

        def doc
          @document
        end

        # A character the font lacks would print as an empty box.
        def ensure_printable
          glyphs = resolve_font(font, []).first.ttf
          missing = doc.texts.join.each_char.reject { |char| char.match?(/\s/) || glyphs.glyph_id(char.ord).positive? }.uniq
          raise UnsupportedText, missing.first(10).join if missing.any?
        end

        def label(key, **)
          I18n.t(key, scope: 'spree.invoices.pdf', **)
        end

        def money(amount)
          Spree::Money.new(amount, currency: doc.currency).to_s
        end

        def percent(rate)
          "#{(rate * 100).round(2).to_s('F').sub(/\.0+\z/, '')}%"
        end

        # At most 40pt tall and 160pt wide. A file the engine cannot read is
        # left out rather than failing the invoice.
        def render_logo
          return if doc.logo.blank?

          logo = Receipts::PDF::Image.load(StringIO.new(doc.logo))
          image StringIO.new(doc.logo), height: [LOGO_HEIGHT, LOGO_MAX_WIDTH.to_f * logo.height / logo.width].min
          move_down 12
        rescue Receipts::PDF::UnsupportedImageError
          nil
        end

        def render_details
          rows = [
            [label('issued_on'), I18n.l(doc.issued_on, format: :long)],
            doc.supplied_on && [label('supplied_on'), I18n.l(doc.supplied_on, format: :long)],
            [label('order'), doc.order_number],
            doc.original_number && [label('corrects'), doc.original_number]
          ].compact

          move_down 12
          table(rows, cell_style: { borders: [], padding: [0, 12, 2, 0] }) { column(0).text_color = MUTED }
        end

        def render_parties
          move_down 16
          table(
            [[party(label('seller'), doc.issuer), party(label('buyer'), doc.buyer)]],
            width: bounds.width, cell_style: { borders: [], inline_format: true, padding: [0, 12, 0, 0], leading: 2 }
          )
        end

        def party(heading, party)
          lines = ["<color rgb='#{MUTED}'>#{heading}</color>", "<b>#{escape(party.name)}</b>"]
          lines += party.address_lines.map { |line| escape(line) }
          lines += party.tax_ids.map do |tax_id|
            "#{label("tax_id_kinds.#{tax_id.kind}", default: label('tax_id'))}: #{escape(tax_id.value)}"
          end
          lines << "#{label('registration_number')}: #{escape(party.registration_number)}" if party.registration_number.present?
          lines.join("\n")
        end

        def escape(value)
          value.to_s.gsub('&', '&amp;').gsub('<', '&lt;').gsub('>', '&gt;')
        end

        def render_lines
          header = %w[description quantity unit_price tax_rate net tax total].map { |key| label(key) }
          rows = doc.lines.map do |line|
            [line.description, line.quantity.to_s, money(line.unit_price), percent(line.tax_rate),
             money(line.net), money(line.tax), money(line.total)]
          end

          move_down 24
          amounts_table([header] + rows, column_widths: [nil, 32, 62, 50, 62, 56, 66], header: true)
        end

        def render_tax_summary
          header = [label('tax_rate'), label('net'), label('tax'), label('total')]
          rows = doc.tax_summary.map { |row| [percent(row.tax_rate), money(row.net), money(row.tax), money(row.total)] }
          totals = [label('total'), money(doc.net_total), money(doc.tax_total), money(doc.total)]

          move_down 20
          amounts_table([header] + rows + [totals], column_widths: [nil, 62, 56, 66], header: true) do
            row(-1).font_style = :bold
            row(-1).size = 10
          end
        end

        def amounts_table(data, column_widths:, **options, &block)
          table(data, width: bounds.width, column_widths: column_widths,
                      cell_style: { borders: [:bottom], border_color: RULE, padding: [5, 4, 5, 4] }, **options) do
            row(0).font_style = :bold
            row(0).text_color = MUTED
            (1...data.first.size).each { |index| column(index).align = :right }
            instance_exec(&block) if block
          end
        end

        def render_notes
          return if doc.note_texts.empty?

          move_down 16
          doc.note_texts.each { |note| text note, color: MUTED }
        end

        def render_footer
          return if doc.footer.blank?

          move_down 24
          self.stroke_color = RULE
          stroke_horizontal_rule
          move_down 8
          text doc.footer, size: 8, color: MUTED
        end
      end
    end
  end
end
