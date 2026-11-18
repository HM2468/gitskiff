# frozen_string_literal: true

require 'test_helper'

class Users::ThemeServiceTest < ActiveSupport::TestCase
  setup do
    @user_id = "theme-test-#{SecureRandom.hex(4)}"
    @other_id = "theme-test-#{SecureRandom.hex(4)}"
  end

  teardown do
    [ @user_id, @other_id ].each { |id| Rails.cache.delete("#{Users::ThemeService::REDIS_KEY_PREFIX}:#{id}") }
  end

  test 'without a stored choice the default theme is returned' do
    assert_equal 'classic', Users::ThemeService.new(@user_id).get
  end

  test 'a stored theme is read back per user' do
    Users::ThemeService.new(@user_id).set('frame')

    assert_equal 'frame', Users::ThemeService.new(@user_id).get
    assert_equal 'classic', Users::ThemeService.new(@other_id).get
  end

  test 'unknown values fall back to the default on write and on read' do
    Users::ThemeService.new(@user_id).set('neon')
    assert_equal 'classic', Users::ThemeService.new(@user_id).get

    Rails.cache.write("#{Users::ThemeService::REDIS_KEY_PREFIX}:#{@user_id}", 'stale-theme')
    assert_equal 'classic', Users::ThemeService.new(@user_id).get
  end
end
