module Spree
  module Mcp
    # Invoice and order-document files, offered as MCP resources.
    #
    # Resource templates rather than a list: a store holds thousands of
    # invoices, so nothing is enumerated. The model finds the record with
    # `search_resources` and reads its file by id.
    #
    # The bytes come from the Admin API's own download endpoint, called with
    # the caller's credential, so who may read a file is decided there and
    # nowhere else: an invoice costs what its order costs, a commission
    # invoice what a payout costs, and another store's file does not exist.
    module Documents
      # Each kind of file, and the Admin API resource whose `download`
      # operation serves it. A resource that lives under a parent takes the
      # parent's id first: `spree+order-document://<order id>/<document id>`.
      KINDS = [
        {
          scheme: 'spree+invoice',
          resource: 'invoices',
          name: 'invoice_file',
          title: 'Invoice file',
          description: 'The file of one invoice, receipt or credit note. ' \
                       'Find the record with search_resources on `invoices` and read it by its id.',
          mime_type: 'application/pdf'
        },
        {
          scheme: 'spree+order-document',
          resource: 'order_documents',
          name: 'order_document_file',
          title: 'Order document file',
          description: 'The file of one document attached to an order: a PDF, an image, a spreadsheet or a ' \
                       'Word file. List an order\'s documents with search_resources on `order_documents`, ' \
                       'passing the order as `parent_id`, and read one by the order\'s id and its own.'
        }
      ].freeze

      # A file a client is handed whole. An upload may be 10 MB and base64
      # adds a third, which is more than a response should carry and more
      # than most clients will take; invoices and scans sit far below this.
      MAX_BLOB_BYTES = 5.megabytes

      # A CSV is returned as text, which lands in the model's context as it
      # is, so it is held to the cap exports are. Every other type an order
      # document accepts (PDF, images, Word, Excel, OpenDocument) is a blob
      # under its own type, for the client to open the way it opens that type.
      CSV_TYPE = 'text/csv'.freeze
      EXCEL_TYPE = 'application/vnd.ms-excel'.freeze

      DASHBOARD = 'Download it from the dashboard instead.'.freeze

      class << self
        # Nothing is listed; see {.templates}.
        #
        # @return [Array]
        def list(_context)
          []
        end

        # @param context [Spree::AgentTools::Context]
        # @return [Array<MCP::ResourceTemplate>] one per kind this caller may read
        def templates(context)
          KINDS.filter_map do |kind|
            entry = entry_for(kind)
            next unless entry&.readable_by?(context)

            ::MCP::ResourceTemplate.new(
              uri_template: "#{kind[:scheme]}://#{segments(entry).map { |name| "{#{name}}" }.join('/')}",
              **kind.slice(:name, :title, :description, :mime_type)
            )
          end
        end

        # @param context [Spree::AgentTools::Context]
        # @param uri [String]
        # @return [Array<Hash>, nil] contents, or nil when there is no such
        #   file this caller may read
        def read(context, uri)
          scheme, _, rest = uri.to_s.partition('://')
          entry = entry_for(KINDS.find { |kind| kind[:scheme] == scheme })
          return if entry.nil?

          *parents, id = rest.split('/', -1)
          return unless parents.size == segments(entry).size - 1
          # `invc_1.json` would read the record and then miss the download
          # route, which reads as a file lost from storage.
          return unless [*parents, id].all? { |segment| Spree::PrefixedId.prefixed_id?(segment) }

          ids = { id: id, parent_id: parents.first }
          path = entry.path_for(:show, **ids)
          # The endpoint answers 404 for a file of another store and for one
          # this credential's scopes do not cover, so there is no second
          # permission check here.
          record = path && dispatch(context, path)
          return unless record&.success?

          file = record.data.to_h
          size = file['file_byte_size'].to_i
          return unless size.positive?

          csv = csv?(file)
          return [too_large(uri, file)] if size > (csv ? Exports::MAX_INLINE_BYTES : MAX_BLOB_BYTES)

          [contents(uri, file, dispatch(context, entry.path_for(:download, **ids)), csv: csv)]
        end

        private

        def entry_for(kind)
          kind && Spree::AgentTools::ResourceMap.find(kind[:resource])
        end

        # The ids a URI carries, in order: the parent's when the resource is
        # nested, then the record's own.
        def segments(entry)
          [entry.parent_param(:download), 'id'].compact
        end

        def dispatch(context, path)
          Spree::AgentTools::ApiDispatch.new(context).call(method: :get, path: path)
        end

        # A browser on a machine with Excel declares a `.csv` as a workbook,
        # and the declared type is the one stored, so that one type is told
        # apart by the file's name. No other type is: a PDF named `scan.csv`
        # is a PDF.
        def csv?(file)
          type = file['file_content_type']
          type == CSV_TYPE || (type == EXCEL_TYPE && File.extname(file['file_filename'].to_s).casecmp?('.csv'))
        end

        def contents(uri, file, download, csv:)
          bytes = download.content.to_s
          # The record was readable a moment ago, so a download that fails
          # now is storage, not permission. One that broke part way still
          # answered 200, and half a PDF is worse than none: the model would
          # describe pages it was not shown.
          unless download.success? && bytes.bytesize == file['file_byte_size']
            return notice(uri, "#{file['file_filename']} could not be read from storage. #{DASHBOARD}")
          end

          text = bytes.dup.force_encoding(Encoding::UTF_8) if csv
          # A CSV in another encoding is still the file; it goes as bytes
          # rather than as text JSON cannot carry.
          return { uri: uri, mimeType: CSV_TYPE, text: text } if text&.valid_encoding?

          { uri: uri, mimeType: file['file_content_type'].presence || 'application/octet-stream', blob: Base64.strict_encode64(bytes) }
        end

        def too_large(uri, file)
          size = ActiveSupport::NumberHelper.number_to_human_size(file['file_byte_size'])
          notice(uri, "#{file['file_filename']} is #{size}, too large to read here. #{DASHBOARD}")
        end

        def notice(uri, text)
          { uri: uri, mimeType: 'text/plain', text: text }
        end
      end
    end
  end
end
