# frozen_string_literal: true

module Discussions
  # Shared base of the activities / comments / attachments panel services.
  # Works on any subject Discussions::Permissions supports (Ticket, WikiEntry).
  #
  # Lists are newest first and paged by an id cursor: params[:before_id] is the
  # id of the last row already shown, params[:per_page] the page size.
  class BaseService < Service::Base
    attr_reader :subject, :permissions

    def initialize(subject, current_user, params = {})
      @subject      = subject
      @current_user = current_user
      @params       = params
      @permissions  = Permissions.for(subject, current_user)
    end

    # Tab badge counts, shared by every panel response
    def self.counts(subject)
      { comments: subject.comments.count, attachments: subject.attach_files.count }
    end

    protected

    def forbidden
      error(I18n.t('discussions.errors.forbidden'), http_status: 403)
    end

    def not_found
      error(I18n.t('discussions.errors.not_found'), http_status: 404)
    end

    def per_page
      clamp_per_page(params[:per_page], default: PAGE_SIZE_XL)
    end

    def before_id
      id = params[:before_id].to_i
      id.positive? ? id : nil
    end

    # One newest-first page of scope; next_cursor is nil on the last page
    def cursor_page(scope)
      scope = scope.where(scope.arel_table[:id].lt(before_id)) if before_id
      rows  = scope.reorder(id: :desc).limit(per_page + 1).to_a
      has_more = rows.size > per_page
      rows = rows.first(per_page)
      { records: rows, next_cursor: (rows.last.id if has_more) }
    end
  end
end
