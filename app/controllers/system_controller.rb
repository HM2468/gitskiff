# frozen_string_literal: true

class SystemController < ApplicationController
  before_action :authenticate_user!

  def users
    users = User.active.select(:id, :name, :username, :avatar)
    users = filter_users(users)
    users = users.order(Arel.sql('LOWER(username) ASC')).page(page_param).per(per_page_param(default: 30, max: 100))

    render json: {
      items: users.map { |user| serialize_user(user) },
      total: users.total_count
    }
  end

  private

  def filter_users(users)
    query = params[:q].to_s.strip.downcase
    return users if query.blank?

    users.where('LOWER(username) LIKE :query OR LOWER(name) LIKE :query', query: "%#{query}%")
  end

  def serialize_user(user)
    {
      id: user.id,
      name: user.name.presence || user.username,
      username: user.username,
      avatar_html: render_to_string(partial: 'shared/avatar',
                                    locals: { subject: user, size: :sm },
                                    formats: [ :html ])
    }
  end
end
