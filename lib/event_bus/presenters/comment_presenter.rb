# frozen_string_literal: true

module EventBus
  module Presenters
    class CommentPresenter < Base
      private

      def build_title
        t('note.created', actor: actor_name, ref: target_ref)
      end

      def build_body_md
        lines = []
        lines << "**[#{target_ref}](#{build_url})**" if build_url.present?
        lines << ''
        lines << t('note.comment_by', actor: actor_name)
        lines << ''
        lines << quote(subject['body'])
        lines << ''
        lines << "- **#{t('field.time')}**: #{occurred_label}"
        lines.join("\n")
      end

      # "PR !4: Title" / "Bug #C9XG5A: Title" / "commit 1a2b3c4d"
      def target_ref
        title = subject['target_title']
        case subject['target_type']
        when 'PullRequest'
          [ "PR !#{subject['target_iid']}", title ].compact_blank.join(': ')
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
