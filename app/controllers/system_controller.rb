# frozen_string_literal: true

class SystemController < ApplicationController
  before_action :authenticate_user!

  def users
    users = User.active.select(:id, :name, :username, :avatar)
    users = filter_users(users)
    users = users.order(Arel.sql('LOWER(username) ASC')).page(page_param).per(per_page_param)

    render json: {
      items: users.map { |user| serialize_user(user) },
      total: users.total_count
    }
  end

  private

  def filter_users(users)
    exclude_ids = params[:exclude_ids].to_s.split(',').map(&:to_i).reject(&:zero?)
    users = users.where.not(id: exclude_ids) if exclude_ids.any?

    query = params[:q].to_s.strip.downcase
    return users if query.blank?

    users.where('LOWER(username) LIKE :query OR LOWER(name) LIKE :query', query: "%#{query}%")
  end

  def serialize_user(user)
    display_name = user.name.presence || user.username
    {
      id: user.id,
      name: display_name,
      avatar_url: user.avatar_url,
      avatar_color: helpers.ui_avatar_color(display_name)
    }
  end
end
