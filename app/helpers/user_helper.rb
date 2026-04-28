module UserHelper
  COLOR_SCHEMES = {
    1 => 'white',
    2 => 'black',
    3 => 'solarized-dark',
    4 => 'monokai'
  }
  COLOR_SCHEMES.default = 'white'

  def user_data(user, user_remark: false)
    user = User.find_by_id(user) if user.is_a?(Integer)
    return if user.blank?

    base = {
      id: user.id,
      name: user.display_name,
      nickname: user.display_name,
      username: user.username,
      avatar_url: '',
      path: user_path(user),
      is_admin: user.admin_role?,
      limited: user.limited?,
      color_scheme_class: user_color_scheme_class,
      block: user.block?
    }

    base = base.merge(name: user_nickname(user)) if user_remark && user_remark_id(user)

    base
  end

  alias_method :expose_user_data, :user_data


  def user_page_title(scope = nil)
    title = "#{@user.display_name} (#{@user.username})" if @user.is_a?(User)
    title = "#{scope} - #{title}" if scope.present?
    title
  end

  def user_color_schema(_user = nil)
    COLOR_SCHEMES[1]
  end

  def user_color_scheme_class
    COLOR_SCHEMES[1]
  end

  def user_color_scheme_id
    1
  end

  def user_remark_description(user)
    user.remark_by(current_user).try(:description) if defined?(current_user)
  end

  def user_nickname(user)
    current_user.user_nickname(user) rescue user.display_name
  end

  def user_remark_id(user)
    user.remark_by(current_user).try('id') if defined?(current_user)
  end

  def load_personal_info_data(user)
    return {
      followers: 0,
      following: 0,
      starred: 0,
      watched: 0
    } unless user.is_a?(User)
    stared_repos = user.stared_repos.unblock
    watched_repos = user.watched_repos.unblock
    is_authorized = authorized_user?(user)
    stared_repos = stared_repos.public_only unless is_authorized
    watched_repos = watched_repos.public_only unless is_authorized
    type = is_authorized ? 'self' : 'other'
    key = "#{user.id}_#{type}_followers_starred_following_watched"
    Rails.cache.fetch(key, expires_in: 1.day) do
      {
        followers: user.followers_ref.self_active.count,
        following: user.following_ref.user_active.count + user.following_ref.left_join_namespace.count,
        starred: stared_repos.count,
        watched: watched_repos.count
      }
    end
  end

  def user_profile_i18n_data
    html_escape(feed_i18n_hash.merge(
      no_contributions:    t('users.profile.no_contributions'),
      no_activity:         t('users.profile.no_activity'),
      loading:             t('users.profile.loading'),
      less:                t('users.profile.contribution_less'),
      more:                t('users.profile.contribution_more'),
      contributions_count: t('users.profile.contributions_count'),
      longest_streak:      t('users.profile.longest_streak'),
      current_streak:      t('users.profile.current_streak'),
      days:                t('users.profile.days'),
      times:               t('users.profile.times'),
    ).to_json)
  end

  def show_add_email_guide?
    return false unless @user.is_a?(User)
    is_current_user?(@user) && @user.is_virtual_email? && !session[:close_add_email_guide]
  end

  def show_active_email_guide?
    return false unless @user.is_a?(User)
    is_current_user?(@user) && !@user.is_virtual_email? && !@user.confirmed_at? && !session[:close_active_email_guide]
  end

  def team_member_path(user, team)
    return user_path(user) unless team.is_a?(Team) && user.in_the_team?(team)
    "/#{team.path}/dashboard/members/#{user.username}"
  end
end
