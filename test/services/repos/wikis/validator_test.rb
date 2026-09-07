# frozen_string_literal: true

require 'test_helper'
require Rails.root.join('app/services/repos/wikis/base_service')

class Repos::Wikis::ValidatorTest < ActiveSupport::TestCase
  test 'accepts file type from the new page form' do
    assert_nothing_raised do
      Repos::Wikis::Validator.check!(:create, title: 'New page', type: 'file', parent_id: 0)
    end
  end

  test 'accepts folder type' do
    assert_nothing_raised do
      Repos::Wikis::Validator.check!(:create, title: 'Guides', type: 'folder', parent_id: 0)
    end
  end

  test 'rejects an unsupported type' do
    assert_raises(Repos::Wikis::ValidationError) do
      Repos::Wikis::Validator.check!(:create, title: 'New page', type: 'unknown', parent_id: 0)
    end
  end
end
