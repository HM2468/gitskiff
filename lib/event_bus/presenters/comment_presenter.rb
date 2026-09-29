# frozen_string_literal: true

module EventBus
  module Presenters
    class CommentPresenter < Base
      private

      def build_title
        t('note.created', actor: actor_name, ref: target_ref(compact: true))
      end

      def build_body_md
        lines = []
        lines << "**[#{target_ref}](#{build_url})**" if build_url.present?
        lines << ''
        # The title already names the actor, so the quote needs no "X wrote:" lead-in
        lines << quote(subject['body'])
        lines.join("\n")
      end

      # "PR Title" (compact: "PR !4 (team/repo)") / "Bug #C9XG5A: Title" / "commit 1a2b3c4d"
      def target_ref(compact: false)
        title = subject['target_title']
        case subject['target_type']
        when 'PullRequest'
          compact || title.blank? ? "PR #{pr_ref(subject['target_iid'])}" : "PR #{title}"
        when 'Ticket'
          ref = subject['target_ident'].present? ? "#{subject['target_type_name']} ##{subject['target_ident']}".strip : nil
          [ ref, title ].compact_blank.join(': ').presence || t('note.ticket')
        else
          subject['commit_id'].present? ? t('note.commit_ref', sha: subject['commit_id'].to_s.first(8)) : t('note.commit')
        end
      end
    end
  end
end
