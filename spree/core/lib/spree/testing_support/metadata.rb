# Define `new_record` in the including group: an unsaved, valid record.
#
# @param factory [Symbol] @deprecated the record's factory, used when there is no `new_record`
shared_examples_for 'metadata' do |factory: described_class.name.demodulize.underscore.to_sym|
  subject { respond_to?(:new_record) ? new_record.tap(&:save!) : FactoryBot.create(factory) }

  it 'stores metadata, readable by symbol or string key' do
    expect(subject.metadata).to eq({})

    subject.metadata[:color] = 'red'
    subject.save!

    reloaded = described_class.find(subject.id)
    expect(reloaded.metadata[:color]).to eq('red')
    expect(reloaded.metadata['color']).to eq('red')
  end
end
