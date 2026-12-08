require 'spec_helper'

RSpec.describe Spree::Gtin do
  describe '.normalize' do
    # Check digits worked by hand with GS1's 3-1 weighting, and the first
    # four are the published UPC-A, EAN-13, EAN-8 and ISBN-13 examples.
    {
      'UPC-A (GTIN-12)' => '036000291452',
      'EAN-13 (GTIN-13)' => '4006381333931',
      'EAN-8 (GTIN-8)' => '73513537',
      'ISBN-13' => '9780306406157',
      'ITF-14 (GTIN-14)' => '10036000291459'
    }.each do |kind, gtin|
      it "accepts a #{kind}" do
        expect(described_class.normalize(gtin)).to eq(gtin)
      end
    end

    it 'removes spaces and hyphens' do
      expect(described_class.normalize(' 0 36000-29145-2 ')).to eq('036000291452')
    end

    it 'accepts an integer' do
      expect(described_class.normalize(4_006_381_333_931)).to eq('4006381333931')
    end

    it 'rejects a wrong check digit' do
      expect(described_class.normalize('036000291453')).to be_nil
      expect(described_class.normalize('4006381333932')).to be_nil
    end

    it 'rejects a length GTINs do not have' do
      expect(described_class.normalize('1234567')).to be_nil
      expect(described_class.normalize('123456708')).to be_nil
      expect(described_class.normalize('03600029145')).to be_nil
      expect(described_class.normalize('100360002914590')).to be_nil
    end

    it 'rejects letters and other characters' do
      expect(described_class.normalize('03600029145A')).to be_nil
      expect(described_class.normalize('036000.291452')).to be_nil
      expect(described_class.normalize('SKU-1234')).to be_nil
    end

    it 'rejects nil and blank values' do
      expect(described_class.normalize(nil)).to be_nil
      expect(described_class.normalize('')).to be_nil
      expect(described_class.normalize(' - ')).to be_nil
    end

    # Google refuses the GS1 prefixes for in-store use (02, 04, 2) and coupons
    # (05, 98, 99), read on the 13-digit form.
    it 'rejects restricted circulation and coupon numbers' do
      expect(described_class.normalize('2000000000015')).to be_nil # EAN-13, prefix 2
      expect(described_class.normalize('212345678909')).to be_nil  # UPC, 02
      expect(described_class.normalize('400638133390')).to be_nil  # UPC, 04
      expect(described_class.normalize('512345678900')).to be_nil  # UPC coupon, 05
      expect(described_class.normalize('9812345678902')).to be_nil # EAN-13 coupon, 98
    end

    it 'rejects a GTIN-8 in the restricted circulation range' do
      expect(described_class.normalize('20000004')).to be_nil
      expect(described_class.normalize('73513537')).to eq('73513537')
    end

    # Leading zeros do not change the check digit, and GS1 keeps the 13-digit
    # prefixes 0000000 to 0000099 for GTIN-8s written in a longer form.
    it 'judges a GTIN-8 padded with zeros by the GTIN-8 rules' do
      %w[000020000004 0000020000004 00000020000004].each do |padded|
        expect(described_class.normalize(padded)).to be_nil
      end
      %w[000073513537 0000073513537 00000073513537].each do |padded|
        expect(described_class.normalize(padded)).to eq(padded)
      end
    end

    it 'rejects a GTIN-14 that packs a restricted GTIN-8' do
      expect(described_class.normalize('10000020000001')).to be_nil
      expect(described_class.normalize('10000073513534')).to eq('10000073513534')
    end

    it 'reads the prefix after the packaging indicator of a GTIN-14' do
      expect(described_class.normalize('20036000291456')).to eq('20036000291456')
      expect(described_class.normalize('12000000000012')).to be_nil
    end
  end

  describe '.valid?' do
    it 'is true for a GTIN and false otherwise' do
      expect(described_class.valid?('4006381333931')).to be(true)
      expect(described_class.valid?('4006381333932')).to be(false)
      expect(described_class.valid?(nil)).to be(false)
    end
  end
end
