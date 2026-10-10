# frozen_string_literal: true

module Discussions
  # Activity log (operate_logs) of a ticket or KB doc, newest first.
  class ActivityListService < BaseService
    def call
      return forbidden unless permissions.readable?

      page = cursor_page(OperateLogs::Queries.for(subject, current_user:).call)
      field_ids = page[:records].filter_map(&:ticket_field_id).uniq
      fields = field_ids.any? ? TicketField.where(id: field_ids).index_by(&:id) : {}

      success(payload: page.merge(fields:))
    end
  end
end
