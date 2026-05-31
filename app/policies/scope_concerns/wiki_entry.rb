# frozen_string_literal: true

module ScopeConcerns
  module WikiEntry
    extend ActiveSupport::Concern
    included do
      def resolve_wiki_entries(entries = nil)
        entries ||= @team.wiki_entries
        return entries if member_role.global_read_doc?
        return ::WikiEntry.none unless member_role&.read_doc?
        wiki_entries_auth_filter(entries)
      end

      private

      def wiki_entries_auth_filter(entries)
        allowed_ids = entries.select { |e| e.creator_id == user.id }.map(&:id)

        entries.each do |entry|
          next if allowed_ids.include?(entry.id)

          @all_entry_perms ||= team.wiki_entry_permissions
                                   .order('target_type desc')
                                   .group_by(&:entry_id)
          perms = @all_entry_perms[entry.id]

          if perms.present?
            perm = pick_permission_by_priority(perms)
            if perm.present? && perm.access_level > WikiEntryPermission::NO_AUTH
              allowed_ids << entry.id
            elsif perm.blank? && ::WikiEntry::READ_AUTHS.include?(entry.public)
              allowed_ids << entry.id
            end
          else
            allowed_ids << entry.id if ::WikiEntry::READ_AUTHS.include?(entry.public)
          end
        end

        entries.where(id: allowed_ids)
      end

      def pick_permission_by_priority(perms)
        user_perms = perms.select { |p| p.user_type? && p.target_id == user.id }
        return user_perms.first if user_perms.present?

        @priority_repo_ids ||= resolve_repo_ids
        repo_perms = perms.select { |p| p.repo_type? && @priority_repo_ids.include?(p.target_id) }
        repo_perms.first if repo_perms.present?
      end
    end
  end
end
