require 'spec_helper'

RSpec.describe Spree::Api::V3::Admin::Collections::PublicationsController, type: :controller do
  use_record_fixtures

  it_behaves_like 'channel publications endpoint', :collection
end
