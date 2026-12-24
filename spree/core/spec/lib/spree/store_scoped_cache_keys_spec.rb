require 'spec_helper'

# Tripwire for the store-scoped cache-key constraint
# (docs/plans/6.0-store-context-and-first-run-setup.md): a cache entry whose
# key omits the store leaks one store's data into another's responses the
# moment two stores share a deployment. Every Rails.cache call site in core
# and api must either build its key from the store (or a store-scoped
# record's cache_key_with_version) or appear in the reviewed allowlist below
# with the reason it is global by design.
#
# When this spec fails on a call site you added: include the store in the
# key, or — only if the data is genuinely installation-wide — add an
# allowlist entry with a justification.
RSpec.describe 'Store-scoped cache keys' do
  CACHE_CALL = /Rails\.cache\.(?:fetch|read|write|delete)\b/
  # A call line counts as store-scoped when the key expression visibly
  # carries the store or a record identity (record cache keys embed globally
  # unique ids, so they cannot collide across stores).
  SCOPED_HINT = /cache_key_with_version|current_store|store\.id|store_id/

  # path (relative to the spree/ directory) => [reviewed call count,
  # justification]. Every reason must say why the cached data is safe to
  # share across stores. The count pins the review: adding a cache call to
  # an allowlisted file fails the audit until the new call is reviewed and
  # the count bumped.
  let(:allowlist) do
    {
    'core/app/models/spree/authentication/strategies/oidc_strategy.rb' => [3,
      'JWKS + discovery documents are per identity provider, keyed by the ' \
      'provider\'s configured cache_key_prefix; providers are application-level ' \
      'configuration, not store data.'],
    'api/app/controllers/spree/api/v3/store/products/filters_controller.rb' => [1,
      'filters_cache_key embeds current_store.id, currency, locale and the ' \
      'catalog fingerprint — scoped, just built outside the call line.'],
    'api/app/controllers/concerns/spree/api/v3/rate_limit_headers.rb' => [1,
      'Rate-limit budgets are per credential by design: API keys are ' \
      'store-bound, and a staff JWT\'s budget deliberately spans stores.'],
    'core/app/services/spree/update_check.rb' => [2,
      'The update check answers which Spree releases are newer than the ' \
      'running version: one installation-wide fact, keyed by Spree.version, ' \
      'holding no store data.'],
    'core/app/services/spree/diagnostics/error_log.rb' => [4,
      'Recent Spree errors for the diagnostics report: an installation-wide ' \
      'log holding only error classes and code locations, never store data.'],
    'api/app/controllers/concerns/spree/api/v3/idempotent.rb' => [
      7,
      'idempotency_cache_key partitions by credential AND the resolved ' \
      'store, so replays cannot cross stores; the in-progress claim ' \
      '(idempotency_lock_key) is that same key with a :lock suffix, and the ' \
      'link from a user\'s account (account_key) has the same partition.'
    ],
    'core/app/services/spree/guarded_fetch.rb' => [2, 'A public document fetched from an address, such as an AI ' \
                                                      'agent\'s profile, keyed by a digest of that address: the ' \
                                                      'same answer for every store, holding no store data.'],
    'api/app/services/spree/agent_order_webhooks/deliver.rb' => [6, 'sent_key and claim_key embed the store\'s id and the ' \
                                                                    'purchase\'s prefixed id — scoped, just built ' \
                                                                    'outside the call line.'],
    'core/lib/spree/agent_tools/call_log.rb' => [7, 'Stuck-agent counters, last failure and client name: ' \
                                                    'run_key, failure_key and client_key embed the store\'s ' \
                                                    'prefixed id and a digest of the caller and conversation ' \
                                                    'or registration — scoped, just built outside the call line.']
    }
  end

  SPREE_ROOT = File.expand_path('../../../../..', __dir__)

  # Computed once at load — both examples read it, and the glob + scan over
  # two gem trees is the expensive part of this spec.
  CALL_SITES = Dir.glob(File.join(SPREE_ROOT, 'spree', '{core,api}', '{app,lib}', '**', '*.rb')).flat_map do |file|
    content = File.read(file)
    next [] unless content.include?('Rails.cache')

    relative = file.delete_prefix("#{SPREE_ROOT}/spree/")
    content.each_line.with_index(1).filter_map do |line, line_number|
      next unless line.match?(CACHE_CALL)

      { file: relative, line: line_number, source: line.strip }
    end
  end.freeze

  def call_sites
    CALL_SITES
  end

  it 'every Rails.cache call site is store-scoped or allowlisted with a reason' do
    unaccounted = call_sites.reject do |site|
      site[:source].match?(SCOPED_HINT) || allowlist.key?(site[:file])
    end

    expect(unaccounted).to be_empty, lambda {
      list = unaccounted.map { |s| "  #{s[:file]}:#{s[:line]}  #{s[:source]}" }.join("\n")
      "Cache call sites without a store-scoped key or an allowlist entry:\n#{list}\n\n" \
        'Include the store (or a record cache_key_with_version) in the key, or add a ' \
        "reviewed allowlist entry in #{__FILE__} explaining why the data is global."
    }
  end

  it 'allowlisted files carry exactly their reviewed number of cache calls' do
    actual_counts = call_sites.group_by { |site| site[:file] }.transform_values(&:size)

    mismatched = allowlist.filter_map do |file, (expected, _reason)|
      actual = actual_counts[file] || 0
      "#{file}: reviewed #{expected}, found #{actual}" if actual != expected
    end

    expect(mismatched).to be_empty, lambda {
      "Allowlisted files changed their cache calls — re-review and update the count:\n" \
        "  #{mismatched.join("\n  ")}\n" \
        '(A count of 0 means the entry is stale — remove it.)'
    }
  end
end
