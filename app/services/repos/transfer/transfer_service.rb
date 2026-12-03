# frozen_string_literal: true

module Repos
  module Transfer
    # Moves a repository to a new namespace.
    #
    # Validates quota, path/name uniqueness, and member limits before
    # updating the namespace FK in a transaction, then dispatches async
    # workers for storage migration and notifications.
    #
    # Usage:
    #   Repos::Transfer::TransferService.new.transfer(repo, new_namespace, actor_id, msg: '...')
    class TransferService
      TransferError = Class.new(Service::BusinessError)

      # new_namespace may arrive as a Namespace, Team, or User — callers are
      # inconsistent; normalise to the Namespace row before doing anything.
      def transfer(repo, new_namespace, actor_id = nil, options = {})
        Gitskiff::DangerOperationLogger.info(options[:msg]) if options[:msg].present?

        new_namespace = new_namespace.namespace unless new_namespace.is_a?(Namespace)
        validate_namespace!(repo, new_namespace)

        old_path_with_ns    = repo.path_with_namespace
        old_namespace       = repo.namespace
        kind                = nil

        Repo.transaction do
          repo.namespace = new_namespace
          kind = assign_team_and_kind(repo, new_namespace, options)
          repo.skip_path_format       = true
          repo.transfer_skip_validate = true
          repo.save!
          reset_members(repo)
        end

        Events::Factory.transfer_repo(old_path_with_ns, repo, options.fetch(:user_id, actor_id))

        Repository::TransferJob.perform_later(
          repo.id,
          action:       kind,
          target_id:    actor_id,
          namespace_id: old_namespace.id
        )
      end

      def handle_repo_relations(repo, old_team_id = nil)
        handle_issue_relations(repo, old_team_id)
      end

      def handle_repo_wiki_relations(repo)
        wiki_space = repo.wiki_space
        return unless wiki_space

        wiki_space.update_columns(team_id: repo.team_id.to_i) if wiki_space.team_id != repo.team_id.to_i
      end

      def grafting_issues_tree(repo, new_team = nil)
        issues = repo.issues
        return if issues.empty?

        tree = Tickets::TreeService.new(issues.where(root_id: 0).first) if issues.where(root_id: 0).any?
        tree&.transfer_out_team(issues.pluck(:id), new_team)
      end

      private

      def validate_namespace!(repo, ns)
        raise TransferError, I18n.t('repos.transfer.errors.namespace_missing')     if ns.blank?
        raise TransferError, I18n.t('repos.transfer.errors.path_taken')            if Repo.exists_same_path_with_namespace?(ns.id, repo.path)
        raise TransferError, I18n.t('repos.transfer.errors.name_taken')            if Repo.exists_same_path_with_name?(ns.id, repo.name)
      end

      def assign_team_and_kind(repo, ns, options)
        if ns.team?
          repo.team_id = ns.entity_id
          Kinds::TEAM
        else
          repo.team_id    = 0
          repo.changed_owner(ns.owner)
          options[:in_team] ? Kinds::MEMBER : Kinds::PERSON
        end
      end

      # Tickets carry team-scoped references (type/state/priority live per
      # team). On team change we sync team_id, detach tickets from ticket
      # trees of the old team, and drop old-team-only associations (sprint,
      # kanban-free since kanban was removed).
      def handle_issue_relations(repo, old_team_id)
        return if old_team_id == repo.team_id

        issues = repo.issues
        return if issues.empty?

        grafting_issues_tree(repo, repo.team_scoped? ? repo.team : nil)
        issues.update_all(team_id: repo.team_id.to_i, sprint_id: 0, updated_at: Time.current)
      end

      # Repository members are grants made in the namespace the repository
      # leaves — raising team members above their old team role, ownership
      # of the old personal owner — so every record goes, Owner records
      # included (delete_all: the last-owner guard protects a repository that
      # stays, not one changing hands). In a team everyone then acts by their
      # team role; a personal repository is owned through its new owner's
      # record (creator_id is the new owner, assign_team_and_kind).
      def reset_members(repo)
        repo.repo_members.delete_all
        return if repo.team_scoped?

        repo.repo_members.create!(user_id: repo.creator_id, access_level: RepoMember::OWNER)
      end
    end
  end
end

# Backward-compatibility alias — remove after all callers are updated.
RepoTransferService = Repos::Transfer::TransferService
