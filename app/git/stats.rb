# frozen_string_literal: true

class Stats
  attr_accessor :repository, :raw

  def initialize(repository, commit_id = nil)
    commit_id ||= repository.head_commit&.id
    Gitskiff::Git.commit_id!(commit_id)

    @repository = repository
    @raw = GitObject::Stats.new(@repository, commit_id)
  end

  def committers
    @committers ||= merge_by_account(@raw.committers)
  end

  def authors
    @authors ||= merge_by_account(@raw.authors)
  end

  # description:
  #
  # input:
  #   {committer_email: <OpenStruct email, name, count>}
  #
  # output:
  # [
  #   [user_id, <OpenStruct email, name, count>]
  #   ...
  #   [committer_email, <OpenStruct email, name, count>]
  #   ...
  # ]
  def merge_by_account(contributors)
    committer_emails = contributors.keys.uniq
    return [] if committer_emails.blank?

    users_hash = User.where_group_email(committer_emails)
    contributors_hash = {}
    contributors.each do |email, contributor|
      user = users_hash.find_user(email)

      if user.blank?
        contributors_hash[email] = contributor
      else
        if contributors_hash[user.id].present?
          contributors_hash[user.id].count += contributor.count
        else
          contributors_hash[user.id] = contributor
        end
      end
    end

    contributors_hash.to_a.sort { |a, b| b[1].count <=> a[1].count }
  end

  def method_missing(m, *args, &block)
    @raw.send(m, *args, &block)
  end

  def respond_to?(*method)
    return true if @raw.respond_to?(method.first)
    super
  end
end
