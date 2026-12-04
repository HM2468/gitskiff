# frozen_string_literal: true

module ManualHelper
  MANUAL_INLINE_TAGS = %w[code strong em a br].freeze

  # A link to a page of the current user's manual (Manual), always in a new
  # tab so the page being worked on stays open; the label defaults to the
  # page's title. query: the page's own parameters (repo_roles: repo, role)
  def manual_link_to(doc, label = nil, extra_class: nil, **query)
    link_to user_home_manual_path(current_user.username, doc:, **query),
            target: '_blank', rel: 'noopener',
            class: "inline-flex items-center gap-1 text-sm text-(--color-primary) hover:underline #{extra_class}" do
      safe_join([
        remix_icon(:manual, extra_class: 'text-base'),
        tag.span(label || t("manuals.#{doc}.title")),
        remix_icon(:external_link, extra_class: 'text-xs')
      ])
    end
  end

  # Text of a manual article (config/locales/manuals.*.yml) with its few
  # inline tags kept; anything else is stripped
  def manual_inline(text)
    sanitize(text.to_s, tags: MANUAL_INLINE_TAGS, attributes: %w[href])
  end
end
