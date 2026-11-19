# frozen_string_literal: true

# Only repository wikis use this policy; KB access belongs to WikiEntry.
class WikiSpacePolicy < ApplicationPolicy
  def read! = RepoPolicy.new(@user, @record.repo).read_wiki!
  alias read_wiki! read!

  def update! = RepoPolicy.new(@user, @record.repo).write_wiki!
  alias write_wiki! update!

  def destroy! = RepoPolicy.new(@user, @record.repo).destroy_wiki!
end
