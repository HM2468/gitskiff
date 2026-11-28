# frozen_string_literal: true

# Team template settings. System templates (SystemTemplates) are shown as-is;
# a TeamTemplate row is written only when the saved content differs from the
# system template, and removed again when it matches or is reset.
class TeamTemplatesController < ApplicationController
  before_action :authenticate_user!
  before_action :find_team
  before_action :authorize_team_template!
  before_action { @sidebar_tab = 'settings'; @sub = 'templates' }
  before_action :find_target, only: %i[edit update destroy]

  def index
    @ticket_types = TicketType.where(team_id: @team.id).order(:serial)
    @customized   = @team.team_templates.includes(:updated_by).index_by { |t| [ t.kind, t.ticket_type_id ] }
  end

  def edit
    @record         = find_record
    @system_content = resolver.system_content(@kind, @ticket_type)
    @content        = @record ? @record.content : @system_content
  end

  def update
    content = params[:content].to_s
    record  = find_record

    if normalize(content) == normalize(resolver.system_content(@kind, @ticket_type))
      record&.destroy!
    else
      record ||= @team.team_templates.new(kind: @kind, ticket_type: @ticket_type, created_by_id: current_user.id)
      unless record.update(content:, updated_by_id: current_user.id)
        return redirect_to(edit_path, alert: record.errors.full_messages.to_sentence)
      end
    end

    redirect_to team_template_list_path(@team_ns), notice: t('teams.settings.templates.saved')
  end

  def destroy
    find_record&.destroy!
    redirect_to team_template_list_path(@team_ns), notice: t('teams.settings.templates.reset_done')
  end

  private

  # Sets @kind and, for ticket templates, the team-owned @ticket_type.
  def find_target
    @kind = params[:kind].to_s
    return render_404 unless TeamTemplate::KINDS.include?(@kind)
    return unless @kind == TeamTemplate::KIND_TICKET

    @ticket_type = TicketType.find_by(id: params[:ticket_type_id], team_id: @team.id)
    render_404 unless @ticket_type
  end

  def find_record
    @team.team_templates.find_by(kind: @kind, ticket_type_id: @ticket_type&.id)
  end

  def resolver
    @resolver ||= TeamTemplates::Resolver.new(@team)
  end

  def edit_path
    if @ticket_type
      team_ticket_template_edit_path(@team_ns, @ticket_type.id)
    else
      team_template_edit_path(@team_ns, @kind)
    end
  end

  # Line endings and surrounding whitespace are not treated as changes.
  def normalize(text)
    text.to_s.gsub(/\r\n?/, "\n").strip
  end

  def find_team
    @team = Team.find_by(complete_path: params[:namespace]) || Team.find_by(path: params[:namespace])
    return render_404 unless @team

    @team_ns = @team.complete_path.presence || @team.path
  end

  def authorize_team_template!
    render_403 unless @team.setting_scope_allowed?(current_user, :template)
  end
end
