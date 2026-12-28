# frozen_string_literal: true

# Activities / comments / attachments panel of a team KB doc.
class Teams::KbDocDiscussionsController < ApplicationController
  include TeamScoped
  include DiscussionActions

  private

  def load_discussion_subject
    @discussion_subject = @team.kb_entries.documents.find_by(id: params[:id])
    render_404 unless @discussion_subject
  end
end
