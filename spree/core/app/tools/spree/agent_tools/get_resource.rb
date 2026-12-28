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
                  'in expand to see a product\'s variants or an order\'s items. ' \
                  'describe_resource lists which ones a resource offers.'
      permission nil

      param :resource, description: 'Resource key — call describe_resource for the list', required: true
      param :id, description: 'The record id as shown in search results, or its number, slug or email', required: true
      param :expand, type: :array, items: :string,
                     description: 'Associations to include, e.g. ["variants"] on a product or ["items", "payments"] on an order'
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

        requested, refusal = expansions(entry, expand)
        return refusal if refusal

        response = dispatch.call(method: :get, path: path,
                                 params: requested.any? ? { expand: requested.join(',') } : {})
        return { error: not_found(entry, id, response) } unless response.success?

        attributes = sanitize(response.data, entry)
        # An empty hash would be reported as a successful lookup of a record
        # with no fields, which is worse than saying the read failed.
        return { error: "Could not read this #{entry.key.singularize}." } if attributes.blank?

        {
          resource: entry.key,
          # The full record for the model to answer from, plus the same
          # compact row `search_resources` returns so the panel can show it
          # as something the merchant can click through to.
          record: attributes,
          records: [RecordSummary.from_payload(entry: entry, payload: attributes)],
          count: 1,
          total: 1
        }
      end

      # An association the serializer does not offer is named back rather than
      # ignored, so a model that guessed learns the real list instead of
      # reading a record that silently lacks what it asked for.
      def expansions(entry, expand)
        # Agents often send the list as one comma-separated string, which read
        # as a single unknown name and was refused every time.
        requested = Array(expand).flat_map { |name| name.to_s.split(',') }.map(&:strip).compact_blank
        return [[], nil] if requested.empty?

        offered = entry.expandable_associations
        unknown = requested - offered
        return [requested, nil] if unknown.empty?

        [nil, { error: "#{entry.key} cannot expand #{unknown.to_sentence}.",
                expandable: offered }]
      end

      # Named, not identified: "Look up Rotary Shaver 9000" is what the
      # merchant is watching happen. A prefixed id is our plumbing.
      def summary(arguments)
        "Look up #{arguments[:id]}"
      end

      private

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
