module Spree
  module AgentTools
    # Fetches one record in full, through the Admin API's own show operation,
    # for when the summary from a search is not enough to answer the question.
    class GetResource < Spree::AgentTool
      tool_name 'get_resource'
      title 'Get a record'
      description 'Fetch one record in full by its id, e.g. prod_86Rf07xd4z, or by what the ' \
                  'merchant calls it: an order\'s number, a product\'s slug, a customer\'s email. ' \
                  'A record\'s associations are left out unless asked for: name them ' \
                  'in expand to see a product\'s variants or an order\'s items, and reach ' \
                  'one level further with a dot, e.g. items.variant. ' \
                  'describe_resource lists which ones a resource offers.'
      permission nil

      param :resource, description: 'Resource key — call describe_resource for the list', required: true
      param :id, description: 'The record id as shown in search results, or its number, slug or email', required: true
      param :expand, type: :array, items: :string,
                     description: 'Associations to include, e.g. ["variants"] on a product or ["items", "payments"] on an order. ' \
                                  'Name one inside another with a dot, e.g. ["items.variant"] or ["variants.prices"]'
      param :parent_id, description: PARENT_ID_DESCRIPTION

      def call(resource:, id:, expand: nil, parent_id: nil)
        entry = ResourceMap.find(resource)
        return unknown_resource(resource) if entry.nil?
        return { error: "You do not have permission to read #{entry.key}." } unless
          entry.readable_by?(context, parent: entry.parent_key(:show), action: :show)

        return { error: "#{entry.key} cannot be fetched one at a time." } if entry.api_path(:show).blank?

        id = resolve_reference(entry.key, id)
        parent_id = resolve_reference(entry.parent_key(:show), parent_id)

        path = entry.path_for(:show, id: id, parent_id: parent_id)
        return nested_resource_error(entry, 'fetched', :show) if path.nil?

        requested, not_expanded = expansions(entry, expand)

        response = dispatch.call(method: :get, path: path,
                                 params: requested.any? ? { expand: requested.join(',') } : {})
        return { error: not_found(entry, id, response) } unless response.success?

        attributes = sanitize(response.data, entry)
        # An empty hash would be reported as a successful lookup of a record
        # with no fields, which is worse than saying the read failed.
        return { error: "Could not read this #{entry.key.singularize}." } if attributes.blank?

        not_expanded += absent_expansions(attributes, requested)

        {
          resource: entry.key,
          # The full record for the model to answer from, plus the same
          # compact row `search_resources` returns so the panel can show it
          # as something the merchant can click through to.
          record: attributes,
          records: [RecordSummary.from_payload(entry: entry, payload: attributes)],
          count: 1,
          total: 1
        }.merge(not_expanded_note(entry, not_expanded))
      end

      # An association the serializer does not offer is named back rather than
      # ignored, so a model that guessed learns the real list instead of
      # reading a record that silently lacks what it asked for. The record is
      # still fetched with the names that can be expanded: refusing the whole
      # call for one wrong name left an agent with nothing to answer from, and
      # one that kept reaching for an association the API does not have, such
      # as an item's variant's product, retried until it was reported stuck.
      #
      # A dotted name such as `items.variant` is the API's own way to expand
      # inside an expanded association. Each segment is checked against the
      # serializer the one before it is written with; checking only the first
      # segment would let a mistyped tail through, and the API drops that tail
      # without a word.
      #
      # @return [Array(Array<String>, Array<String>)] the names to expand, and
      #   why each of the others cannot be
      def expansions(entry, expand)
        requested = expand_names(expand)
        not_expanded = []
        expandable = requested.select do |name|
          reason = refusal_for(entry, name)
          not_expanded << reason if reason
          reason.nil?
        end
        [expandable, not_expanded]
      end

      # Named, not identified: "Look up Rotary Shaver 9000" is what the
      # merchant is watching happen. A prefixed id is our plumbing.
      def summary(arguments)
        "Look up #{arguments[:id]}"
      end

      private

      def not_expanded_note(entry, not_expanded)
        return {} if not_expanded.empty?

        { not_expanded: "#{entry.key} cannot expand #{not_expanded.to_sentence}. The record below leaves " \
                        'those out; read a related record with its own get_resource call.',
          expandable: entry.expandable_associations }
      end

      # A serializer can declare an association it writes only for some
      # records, such as a promotion rule's products, so a name that passed
      # the check can still come back missing. Said, not left silent.
      def absent_expansions(attributes, requested)
        requested.reject { |name| expanded_in?(attributes, name.split('.')) }.
          map { |name| "#{name} (not on this record)" }
      end

      # Whether the record holds the dotted path. An empty list or a nil
      # along the way has nothing to expand into, so it counts as present.
      def expanded_in?(value, segments)
        return true if segments.empty?

        case value
        when Array then value.empty? || value.any? { |element| expanded_in?(element, segments) }
        when Hash
          key = [segments.first, segments.first.to_sym].find { |candidate| value.key?(candidate) }
          !key.nil? && expanded_in?(value[key], segments.drop(1))
        else true
        end
      end

      # Agents send the list in more shapes than the schema asks for: one
      # comma-separated string, or the array itself JSON-encoded into a
      # string. Each read as a single unknown name and was refused every time.
      def expand_names(expand)
        names = Array(expand).flat_map { |value| expand_values(value) }.flat_map { |name| name.to_s.split(',') }
        names.map { |name| name.strip.delete_prefix('"').delete_suffix('"').strip.downcase }.compact_blank.uniq
      end

      # Why a requested name cannot be expanded, or nil when it can. Walks
      # the name one segment at a time; past an association whose serializer
      # cannot be told without a record, the rest is left to the API.
      def refusal_for(entry, name)
        segments = name.split('.', -1)
        return "#{name} (an empty segment)" if segments.any?(&:blank?)

        serializer = entry.serializer_class
        # An association the record always includes, such as an order's
        # market, is already there: asking for it is not a mistake.
        offered = (entry.expandable_associations + ResourceMap.association_names_of(serializer)).uniq
        segments.each_with_index do |segment, index|
          unless offered.include?(segment)
            return name if index.zero?

            parent = segments.first(index).join('.')
            return "#{name} (#{parent} offers #{offered.presence&.to_sentence || 'nothing to expand'})"
          end

          serializer = ResourceMap.nested_serializer(serializer, segment)
          return nil if serializer.nil?

          # Below the top level an always-included association can be passed
          # through as well, such as an item's option_values.
          offered = (ResourceMap.expandable_associations_of(serializer) + ResourceMap.association_names_of(serializer)).uniq.sort
        end
        nil
      rescue NameError
        nil
      end

      def expand_values(value)
        return [value] unless value.is_a?(String) && value.lstrip.start_with?('[')

        # A string that opens with a bracket parses to a list or not at all.
        JSON.parse(value)
      rescue JSON::ParserError
        [value.delete_prefix('[').delete_suffix(']')]
      end

      def dispatch
        @dispatch ||= ApiDispatch.new(context)
      end

      # Sanitized like every other outbound record: this is the one tool that
      # emits a whole serializer hash, so without the filter a serializer that
      # gains a token field would send it straight to the AI vendor — the
      # exact case the filter exists for.
      def sanitize(payload, entry)
        return {} unless payload.is_a?(Hash)

        RecordSummary.sanitize(payload.stringify_keys, entry.key)
      end

      # A record in another store and one that does not exist answer the same
      # way, so a probe learns nothing from the difference.
      def not_found(entry, id, response)
        return response.error_message if response.status != 404

        "No #{entry.key.singularize} found for #{id.inspect}"
      end
    end
  end
end
