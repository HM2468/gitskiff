# frozen_string_literal: true

class PreviewController < ApplicationController
  before_action :authenticate_user!

  def markdown
    render html: helpers.markup('content.md', params[:content].to_s).html_safe
  end

  def editor
    content  = params[:content].to_s
    filename = params[:filename].to_s.presence || 'file'
    html     = Gitskiff::Highlight.highlight(filename, content, line_numbers: true)
    render html: "<div class='blob-code-view overflow-x-auto text-sm font-mono'><div class='highlight'>#{html}</div></div>".html_safe
  end
end
