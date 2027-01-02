require 'spec_helper'

RSpec.describe Spree::TimeZones do
  describe '.normalize' do
    it 'keeps an IANA identifier' do
      expect(described_class.normalize('Europe/Berlin')).to eq('Europe/Berlin')
      expect(described_class.normalize('UTC')).to eq('UTC')
    end

    it 'converts a Rails time zone name' do
      expect(described_class.normalize('Eastern Time (US & Canada)')).to eq('America/New_York')
    end

    # Browsers resolve zones through ICU, which still reports these names.
    it 'converts an old name a browser reports to the current identifier' do
      expect(described_class.normalize('Asia/Calcutta')).to eq('Asia/Kolkata')
      expect(described_class.normalize('Europe/Kiev')).to eq('Europe/Kyiv')
      expect(described_class.normalize('Asia/Saigon')).to eq('Asia/Ho_Chi_Minh')
    end

    it 'maps every old name to a zone the time zone database knows' do
      expect(described_class::LEGACY.values.reject { |zone| described_class.valid?(zone) }).to be_empty
    end

    it 'returns a value that names no zone unchanged' do
      expect(described_class.normalize('Mars/Olympus_Mons')).to eq('Mars/Olympus_Mons')
      expect(described_class.normalize(nil)).to be_nil
    end
  end

  describe '.find' do
    it 'finds the zone an old name stands for' do
      expect(described_class.find('Asia/Calcutta')&.tzinfo&.identifier).to eq('Asia/Kolkata')
    end

    it 'answers nil for a value that names no zone' do
      expect(described_class.find('Mars/Olympus_Mons')).to be_nil
      expect(described_class.find('')).to be_nil
    end
  end
end
