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
        lines << "- **#{t('field.time')}**: #{occurred_at}"
        lines.join("\n")
      end

      def target_ref
        subject['target_title'].presence || t('note.commit')
      end
    end
  end
end
