require 'spec_helper'

RSpec.describe Spree::PaymentResponse do
  describe '#reason_code' do
    it "keeps the provider's own code as a string" do
      expect(described_class.new(false, 'Refused', {}, reason_code: 12).reason_code).to eq('12')
    end

    it 'is nil when the provider gave none' do
      expect(described_class.new(false, 'Refused', {}, reason_code: '').reason_code).to be_nil
    end
  end

  describe '#failure_kind' do
    it 'is nil for a successful response' do
      expect(described_class.new(true, 'Approved', {}, failure_kind: :declined).failure_kind).to be_nil
    end

    it 'defaults to declined for a failed response' do
      expect(described_class.new(false, 'Declined').failure_kind).to eq(:declined)
    end

    it 'keeps the kind the gateway gave' do
      expect(described_class.new(false, 'Authenticate', {}, failure_kind: 'action_required').failure_kind).to eq(:action_required)
    end

    it 'reads an unknown kind as declined' do
      expect(described_class.new(false, 'Nope', {}, failure_kind: :fraud).failure_kind).to eq(:declined)
    end

    it 'keeps a specific kind' do
      expect(described_class.new(false, 'No funds', {}, failure_kind: :insufficient_funds).failure_kind).to eq(:insufficient_funds)
    end
  end

  describe '.general_failure_kind' do
    it 'names the general kind a specific kind belongs to' do
      expect(described_class.general_failure_kind(:incorrect_cvc)).to eq(:incorrect_details)
      expect(described_class.general_failure_kind('card_testing')).to eq(:fraud_suspected)
    end

    it 'names a general kind as itself' do
      expect(described_class.general_failure_kind(:processing_error)).to eq(:processing_error)
    end

    it 'reads a missing or unknown kind as declined' do
      expect(described_class.general_failure_kind(nil)).to eq(:declined)
      expect(described_class.general_failure_kind(:fraud)).to eq(:declined)
    end
  end

  describe 'FAILURE_KINDS' do
    it 'lists every kind once, so each belongs to one general kind' do
      expect(described_class::FAILURE_KINDS).to eq(described_class::FAILURE_KINDS.uniq)
    end
  end

  describe '#initialize' do
    context 'with minimal arguments' do
      subject { described_class.new(true, 'Success') }

      it 'sets success, message and defaults' do
        expect(subject).to be_success
        expect(subject.message).to eq('Success')
        expect(subject.params).to eq({})
        expect(subject.test).to be false
        expect(subject.authorization).to be_nil
        expect(subject.avs_result).to eq('code' => nil)
        expect(subject.cvv_result).to eq('code' => nil, 'message' => nil)
      end
    end

    context 'with all options' do
      subject do
        described_class.new(
          true,
          'Approved',
          { 'transaction_id' => 'tx_1' },
          authorization: 'auth_123',
          avs_result: { code: 'D' },
          cvv_result: { code: 'M', message: 'Match' },
          test: true
        )
      end

      it 'stores authorization' do
        expect(subject.authorization).to eq('auth_123')
      end

      it 'stores avs_result with string keys' do
        expect(subject.avs_result).to eq('code' => 'D')
      end

      it 'stores cvv_result with string keys' do
        expect(subject.cvv_result).to eq('code' => 'M', 'message' => 'Match')
      end

      it 'stores test flag' do
        expect(subject).to be_test
      end

      it 'stores params with indifferent access' do
        expect(subject.params[:transaction_id]).to eq('tx_1')
        expect(subject.params['transaction_id']).to eq('tx_1')
      end
    end
  end

  describe '#requested?' do
    it 'is false with no reference by default' do
      response = described_class.new(true, 'Captured')

      expect(response).not_to be_requested
      expect(response.reference).to be_nil
    end

    it 'carries a requested answer and its reference' do
      response = described_class.new(true, 'Capture requested', {}, requested: true, reference: 'PSP123')

      expect(response).to be_requested
      expect(response.reference).to eq('PSP123')
    end
  end

  describe 'YAML serialization' do
    it 'round-trips through YAML.safe_load' do
      original = described_class.new(true, 'Captured', { 'ref' => '42' },
                                     authorization: 'auth_1', test: true,
                                     avs_result: { code: 'Y' },
                                     cvv_result: { code: 'M', message: 'Match' })

      yaml = original.to_yaml
      restored = YAML.safe_load(yaml, permitted_classes: [described_class, ActiveSupport::HashWithIndifferentAccess])

      expect(restored).to be_a(described_class)
      expect(restored).to be_success
      expect(restored.message).to eq('Captured')
      expect(restored.authorization).to eq('auth_1')
      expect(restored.params['ref']).to eq('42')
      expect(restored.avs_result['code']).to eq('Y')
      expect(restored.cvv_result['code']).to eq('M')
    end

    it 'round-trips a failed response with its failure kind' do
      original = described_class.new(false, 'Declined', {}, failure_kind: :source_invalid)

      restored = YAML.safe_load(original.to_yaml, permitted_classes: [described_class, ActiveSupport::HashWithIndifferentAccess])

      expect(restored.failure_kind).to eq(:source_invalid)
    end
  end
end
