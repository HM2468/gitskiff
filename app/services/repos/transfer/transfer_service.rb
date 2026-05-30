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

      def transfer(repo, new_namespace, actor_id = nil, options = {})
        Gitskiff::DangerOperationLogger.info(options[:msg]) if options[:msg].present?

        validate_namespace!(repo, new_namespace)

        is_in_team          = repo.in_team?
        old_path_with_ns    = repo.path_with_namespace
        old_namespace       = repo.namespace
        kind                = nil

        Repo.transaction do
          repo.namespace = new_namespace
          kind = assign_team_and_kind(repo, new_namespace, options)
          repo.skip_path_format       = true
          repo.transfer_skip_validate = true
          repo.save!
        end

        Events::Factory.transfer_repo(old_path_with_ns, repo, options.fetch(:user_id, actor_id))
        LfsTransferWorker.perform_async(repo.id, old_path_with_ns, new_namespace.path) if is_in_team
        old_namespace.incr_transfer_count
        RepositoryTransferWorker.perform_async(
          repo.id,
          action:       kind,
          target_id:    actor_id,
          namespace_id: old_namespace.id
        )
      end

      def handle_repo_relations(repo, old_team_id = nil)
        handle_ticket_relations(repo, old_team_id)
        handle_milestone_relations(repo, old_team_id)
        handle_member_relations(repo) if old_team_id.present? && repo.in_team?
        cleanup_readonly_if_needed(repo, old_team_id)
      end

      def handle_repo_wiki_relations(repo)
        wiki_info = repo.wiki_info
        return unless wiki_info

        if repo.in_team?
          wiki_info.upgrade_to(repo.team)
        else
          wiki_info.downgrade_from_team
        end
      end

      def grafting_tickets_tree(repo, new_team = nil)
        tickets = repo.tickets.includes(:ticket_type, :ticket_states)

        if new_team.present?
          Repos::Ticket::StateService.new(new_team).transfer_to_team(tickets)
        else
          Repos::Ticket::StateService.new(nil).transfer_out_team(tickets)
        end

        tree = Teams::Ticket::TreeService.new(tickets.where(root_id: 0).first) if tickets.where(root_id: 0).any?
        tree&.transfer_out_team(tickets.pluck(:id), new_team)
      end

      def ticket_dependences_handler(repo); end

      private

      def validate_namespace!(repo, ns)
        raise TransferError, I18n.t('repos.transfer.errors.namespace_missing')     if ns.blank?
        raise TransferError, I18n.t('repos.transfer.errors.path_taken')            if Repo.exists_same_path_with_namespace?(ns.id, repo.path)
        raise TransferError, I18n.t('repos.transfer.errors.name_taken')            if Repo.exists_same_path_with_name?(ns.id, repo.name)
        raise TransferError, I18n.t('repos.transfer.errors.quota_exceeded', count: ns.repo_count_quota) unless ns.can_create_repo?

        unless repo.can_transfer_to?(ns)
          msg = ns.personal? ? I18n.t('repos.transfer.errors.personal_quota_exceeded') : I18n.t('repos.transfer.errors.team_quota_exceeded')
          raise TransferError, msg
        end
      end

      def assign_team_and_kind(repo, ns, options)
        case ns.type
        when 'Team'
          repo.team_id = ns.id
          Repo::REPO_TO['TEAM']
        else
          repo.team_id    = 0
          repo.visibility = 'public' if repo.visibility == 'internal'
          repo.changed_owner(ns.owner)
          options[:in_team] ? Repo::REPO_TO['MEMBER'] : Repo::REPO_TO['PERSON']
        end
      end

      def handle_ticket_relations(repo, old_team_id)
        # implemented in downstream service
      end

      def handle_milestone_relations(repo, old_team_id)
        # implemented in downstream service
      end

      def handle_member_relations(repo)
        # implemented in downstream service
      end

      def cleanup_readonly_if_needed(repo, old_team_id)
        return unless old_team_id.present? && old_team_id > 0 && !repo.is_paid_team_repo?

        repo.repo_info.update!(can_readonly: false) if repo.can_readonly?
        repo.clean_readonly_items
      end
    end
  end
end

# Backward-compatibility alias — remove after all callers are updated.
RepoTransferService = Repos::Transfer::TransferService
