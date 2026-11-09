# frozen_string_literal: true

# Activities / comments / attachments panel actions, shared by every host
# whose subject Discussions::Permissions supports (team tickets, repo issues,
# KB docs). The host defines #load_discussion_subject, which sets
# @discussion_subject or renders 404 / 403.
#
# GETs render a turbo frame (layout false); mutations answer with turbo
# streams that refresh the tab's list and the tab badge counts.
module DiscussionActions
  extend ActiveSupport::Concern

  included do
    before_action :load_discussion_subject
  end

  def activities
    result = Discussions::ActivityListService.new(@discussion_subject, current_user, page_params).call
    return render_service_error(result) unless result.success?

    render partial: 'discussions/activities', layout: false,
           locals: discussion_locals(result.payload)
  end

  def comments
    result = comment_service(page_params).list
    return render_service_error(result) unless result.success?

    render partial: 'discussions/comments', layout: false,
           locals: discussion_locals(result.payload)
  end

  def create_comment
    result = comment_service(body: params[:body]).create
    return render_stream_error(result, 'comments') unless result.success?

    render_comments_refresh
  end

  def show_comment
    result = comment_service.find(params[:comment_id])
    return render_service_error(result) unless result.success?

    render partial: 'discussions/comment', layout: false,
           locals: discussion_locals(comment: result.payload[:comment])
  end

  def edit_comment
    result = comment_service.find(params[:comment_id])
    return render_service_error(result) unless result.success?

    comment = result.payload[:comment]
    return render_403 unless discussion_permissions.comment_editable?(comment)

    render partial: 'discussions/comment_edit_form', layout: false,
           locals: discussion_locals(comment:)
  end

  def update_comment
    result = comment_service(body: params[:body]).update(params[:comment_id])
    return render_stream_error(result, 'comments') unless result.success?

    render turbo_stream: turbo_stream.replace(
      helpers.dom_id(result.payload[:comment]),
      partial: 'discussions/comment', locals: discussion_locals(comment: result.payload[:comment])
    )
  end

  def destroy_comment
    result = comment_service.destroy(params[:comment_id])
    return render_stream_error(result, 'comments') unless result.success?

    render turbo_stream: [
      turbo_stream.remove(helpers.dom_id(result.payload[:comment])),
      *count_streams
    ]
  end

  def attachments
    result = attachment_service(page_params).list
    return render_service_error(result) unless result.success?

    render partial: 'discussions/attachments', layout: false,
           locals: discussion_locals(result.payload)
  end

  def create_attachment
    result = attachment_service(files: params[:files]).create
    return render_stream_error(result, 'attachments') unless result.success?

    render_attachments_refresh
  end

  def destroy_attachment
    result = attachment_service.destroy(params[:attachment_id])
    return render_stream_error(result, 'attachments') unless result.success?

    render turbo_stream: [
      turbo_stream.remove(helpers.dom_id(result.payload[:attach_file])),
      *count_streams
    ]
  end

  # GET .../mention_candidates?q= — users for the comment @mention
  # autocomplete. Tickets only (KB doc comments notify nobody yet); 404 for
  # anyone who may not comment, so the target's existence does not leak.
  def mention_candidates
    return render_404 unless @discussion_subject.is_a?(Ticket) && discussion_permissions.commentable?

    result = Mentions::CandidatesService.new(@discussion_subject, current_user, q: params[:q]).call
    render json: Mentions::CandidatesService.json(result.payload[:users], avatar_color: helpers.method(:ui_avatar_color))
  end

  private

  def page_params
    { before_id: params[:before_id], per_page: params[:per_page] }
  end

  def comment_service(extra = {})
    Discussions::CommentService.new(@discussion_subject, current_user, extra)
  end

  def attachment_service(extra = {})
    Discussions::AttachmentService.new(@discussion_subject, current_user, extra)
  end

  def discussion_permissions
    @discussion_permissions ||= Discussions::Permissions.for(@discussion_subject, current_user)
  end

  def discussion_locals(extra = {})
    { subject: @discussion_subject, permissions: discussion_permissions,
      before_id: params[:before_id].presence }.merge(extra)
  end

  # After a create the first page is re-rendered, so the new rows show on top
  def render_comments_refresh
    result = comment_service.list
    render turbo_stream: [
      turbo_stream.replace('discussion_comments', partial: 'discussions/comments',
                                                  locals: discussion_locals(result.payload).merge(before_id: nil)),
      *count_streams
    ]
  end

  def render_attachments_refresh
    result = attachment_service.list
    render turbo_stream: [
      turbo_stream.replace('discussion_attachments', partial: 'discussions/attachments',
                                                     locals: discussion_locals(result.payload).merge(before_id: nil)),
      *count_streams
    ]
  end

  def count_streams
    Discussions::BaseService.counts(@discussion_subject).map do |kind, count|
      turbo_stream.update("discussion_#{kind}_count", count.to_s)
    end
  end

  def render_service_error(result)
    case result.http_status
    when 404 then render_404
    else render_403
    end
  end

  # Mutation errors show inline above the tab's list
  def render_stream_error(result, kind)
    render turbo_stream: turbo_stream.update("discussion_#{kind}_error",
                                             partial: 'discussions/error', locals: { message: result.message }),
           status: result.http_status || :unprocessable_content
  end
end
