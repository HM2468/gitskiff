# frozen_string_literal: true

# Activities / comments / attachments panel of a team KB doc.
class TeamKbDocDiscussionsController < ApplicationController
  before_action :authenticate_user!

  include TeamScoped
  include DiscussionActions

  private

  def load_discussion_subject
    @discussion_subject = @team.wiki_entries.documents.find_by(id: params[:id])
    render_404 unless @discussion_subject
  end
end
