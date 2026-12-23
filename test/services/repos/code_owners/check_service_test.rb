# frozen_string_literal: true

require 'test_helper'

# Repos::CodeOwners::CheckService: the per-pull-request lock around CODEOWNERS
# assignment (AssignService is replaced by a counter — the assignment itself
# is not what this file tests). One run at a time; the lock never outlives
# its run — PullRequest#code_owner_checking? reads the same key and the merge
# gate refuses while it is held; and a run releases only the lock it took.
class Repos::CodeOwners::CheckServiceTest < ActiveSupport::TestCase
  class Counter
    class << self
      attr_accessor :calls, :while_locked
    end

    def initialize(_pull_request) = nil

    # One assignment run; the case's block runs while the lock is held
    def call
      self.class.calls += 1
      self.class.while_locked&.call
    end
  end

  setup do
    @pull_request = PullRequest.new(id: 123)
    @key = @pull_request.code_owner_lock_key
    Rails.cache.delete(@key)
    Counter.calls = 0
    Counter.while_locked = nil
    stub_singleton_method(Repos::CodeOwners::AssignService, :new) { |pull_request| Counter.new(pull_request) }
  end

  teardown do
    restore_singleton_method(Repos::CodeOwners::AssignService, :new)
    Rails.cache.delete(@key)
  end

  test 'the run that takes the lock assigns, and releases it when done' do
    Counter.while_locked = -> { assert @pull_request.code_owner_checking?, 'the lock is held while assigning' }

    Repos::CodeOwners::CheckService.new(@pull_request).call

    assert_equal 1, Counter.calls
    assert_not @pull_request.code_owner_checking?
  end

  test 'a run that finds the lock held neither assigns nor releases it' do
    Rails.cache.write(@key, 'another run', expires_in: 1.minute)

    Repos::CodeOwners::CheckService.new(@pull_request).call

    assert_equal 0, Counter.calls
    assert_equal 'another run', Rails.cache.read(@key)
  end

  test 'a lock whose run died does not outlive the TTL' do
    Rails.cache.write(@key, 'a dead run', expires_in: Repos::CodeOwners::CheckService::LOCK_TTL)
    travel Repos::CodeOwners::CheckService::LOCK_TTL + 1.minute

    Repos::CodeOwners::CheckService.new(@pull_request).call

    assert_equal 1, Counter.calls
    assert_not @pull_request.code_owner_checking?
  end

  test "a run whose TTL ran out does not release a later run's lock" do
    Counter.while_locked = -> { Rails.cache.write(@key, 'a later run', expires_in: 1.minute) }

    Repos::CodeOwners::CheckService.new(@pull_request).call

    assert_equal 'a later run', Rails.cache.read(@key)
  end
end
