# frozen_string_literal: true

# A user or team namespace. `role` is the current user's team role (team
# namespaces only) with the repository tier it holds (`repo_access_level`:
# a RepoMember access_levels key, `denier` = Repo Denier, no access); pass
# `team_roles: { team_id => TeamRole }` in params to avoid a per-row lookup.
# The `detail` trait adds the team description and member count (preload
# :team / :user).
class NamespaceSerializer
  include Alba::Resource

  attributes :id, :kind
  attribute(:path)     { |o| o.complete_path }
  attribute(:name)     { |o| o.display_name }
  attribute(:avatar_url) { |o| (o.team? ? o.team : o.user)&.avatar_url }
  attribute(:web_url)  { |o| o.web_url }

  attribute :role do |o|
    next nil unless o.team? && o.team

    roles = params[:team_roles]
    role = roles ? roles[o.team.id] : params[:current_user]&.team_role(o.team)
    role && { ident: role.ident, name: role.name, repo_access_level: role.repo_access_level_key }
  end

  trait :detail do
    attribute(:description)   { |o| o.team&.description if o.team? }
    attribute(:members_count) { |o| o.team.team_members.where.not(active: false).count if o.team? && o.team }
  end
end
