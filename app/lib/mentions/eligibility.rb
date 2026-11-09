# frozen_string_literal: true

module Mentions
  # Who a mention on a comment target may reach: active accounts that can read
  # the target. A mention never grants access, so a notification (whose mail
  # quotes the comment) must not go to anyone the target is hidden from.
  #
  #   Mentions::Eligibility.users(%w[alice bob], ticket) # => [#<User alice>]
  class Eligibility
    include PunditCan

    # Users for the given usernames (lowercase), in that order, that may be
    # notified about target
    def self.users(usernames, target)
      new(target).users(usernames)
    end

    def initialize(target)
      @target = target
    end

    def users(usernames)
      return [] if usernames.blank?

      by_name = User.active.where('LOWER(username) IN (?)', usernames).index_by { |u| u.username.downcase }
      readable(usernames.filter_map { |name| by_name[name] })
    end

    # The given (already active) users that can read the target, in order
    def readable(users)
      return [] if read_action.nil?

      users.select { |user| can?(user, read_action, @target) }
    end

    private

    def read_action
      case @target
      when Ticket      then :read_ticket
      when PullRequest then :read
      end
    end
  end
end
