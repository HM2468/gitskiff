# frozen_string_literal: true

module EventBus
  module Presenters
    class CommentPresenter < Base
      private

      # comment.mentions_added: the editor newly @mentioned the recipient
      def build_title
        key = event_key.end_with?('mentions_added') ? 'note.mentioned' : 'note.created'
        t(key, actor: actor_name, ref: target_ref(compact: true))
      end

      def build_body_md
        lines = []
        lines << body_ref_line if build_url.present?
        lines << ''
        # The title already names the actor, so the quote needs no "X wrote:" lead-in
        lines << quote(subject['body'])
        lines.join("\n")
      end

      # PR: "PR title:" stays plain text, only the title (or its fallback) is linked.
      # Ticket / commit: the whole ref stays linked, e.g. "[Bug ISSUE-12: Title](url)".
      def body_ref_line
        if subject['target_type'] == 'PullRequest'
          "**#{t('note.pr_title_label')}** [#{pr_body_title}](#{build_url})"
        else
          "**[#{target_ref}](#{build_url})**"
        end
      end

      def pr_body_title = subject['target_title'].presence || pr_ref(subject['target_iid'])

      # "PR Title" (compact: "PR !4 (team/repo)") / "Bug ISSUE-12: Title" / "commit 1a2b3c4d"
      def target_ref(compact: false)
        title = subject['target_title']
        case subject['target_type']
        when 'WikiEntry'
          t('note.kb_doc', title: title)
        when 'PullRequest'
          compact || title.blank? ? "PR #{pr_ref(subject['target_iid'])}" : "PR #{title}"
        when 'Ticket'
          ref = subject['target_ident'].present? ? "#{subject['target_type_name']} #{subject['target_ident']}".strip : nil
          [ ref, title ].compact_blank.join(': ').presence || t('note.ticket')
        else
          subject['commit_id'].present? ? t('note.commit_ref', sha: subject['commit_id'].to_s.first(8)) : t('note.commit')
        end
      end
    end
  end
end
