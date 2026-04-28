# encoding: utf-8

class Repos::TicketsService < ApplicationService
  attr_accessor :repo, :current_user, :params

  def initialize(current_user, repo, params)
    @repo, @params, @current_user = repo, params, current_user
  end

  def create
    check_ticket_params
    ticket = repo.tickets.create!(params[:ticket])
    { status: 1, ticket: }
  rescue => e
    Gitskiff::AppLogger.info "Repos::TicketsService create error === #{e.message}"
    { status: 0, message: e.message }
  end

  private
  def must_check_captcha
    (Time.now - current_user.created_at) < 7.days && @repo.visibility_public? && !current_user.reliable?
  end

  def check_ticket_params
    unless can?(@current_user, :modify_ticket, @repo)
      params[:ticket].except!(:assignee_id, :milestone_id, :label_ids, :label_names, :collaborators_ids)
    end

    # if must_check_captcha && !verify_rucaptcha?(nil, captcha: params[:captcha])
    # end

    if params[:ticket][:title].blank? || params[:ticket][:title].squeeze(' ')==' '
      raise ServiceException, 'Title cannot be spaces!'

    end

    params[:ticket][:description] = params[:ticket][:description]
    params[:ticket].merge!({
      author_id: current_user.id,
      updated_by_id: current_user.id,
      team_id: repo.team_id
    })
  end
end
