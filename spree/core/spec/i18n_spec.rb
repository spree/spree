require 'spec_helper'
require 'i18n/tasks'

# Missing English keys are checked by scripts/lint/translations.
RSpec.describe I18n do
  let(:i18n) { I18n::Tasks::BaseTask.new }
  let(:inconsistent_interpolations) { i18n.inconsistent_interpolations }

  it 'files are normalized' do
    non_normalized = i18n.non_normalized_paths
    error_message = "The following files need to be normalized:\n" \
                    "#{non_normalized.map { |path| "  #{path}" }.join("\n")}\n" \
                    "Please run `i18n-tasks normalize' to fix"
    expect(non_normalized).to be_empty, error_message
  end

  it 'does not have inconsistent interpolations' do
    error_message = "#{inconsistent_interpolations.leaves.count} i18n keys have inconsistent interpolations.\n" \
                    "Run `i18n-tasks check-consistent-interpolations' to show them"
    expect(inconsistent_interpolations).to be_empty, error_message
  end

  it 'does not mix letters from different alphabets in one word' do
    mixed = Dir[File.expand_path('../config/locales/*.yml', __dir__)].flat_map do |path|
      words = File.read(path).scan(/[[:alpha:]]+/)
      words.select { |word| word.match?(/\p{Latin}/) && word.match?(/[\p{Cyrillic}\p{Greek}]/) }.map { |word| "#{File.basename(path)}: #{word}" }
    end
    expect(mixed).to be_empty, "These words mix letters from different alphabets:\n#{mixed.uniq.join("\n")}"
  end
end
