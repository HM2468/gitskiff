# == Schema Information
#
# Table name: contributions(User contribution records)
#
#  id           :integer          not null, primary key
#  contribution :text
#  count        :integer          default(0)
#  date         :string(191)
#  date_time    :date
#  created_at   :datetime
#  updated_at   :datetime
#  user_id      :integer          not null
#
# Indexes
#
#  index_contributions_on_user_id_and_created_at           (user_id,created_at)
#  index_contributions_on_user_id_and_date_time_and_count  (user_id,date_time,count)
#

class Contribution < ActiveRecord::Base
  belongs_to :user

  KEY = 'CONTRIBUTION_KEY_'.freeze

  scope :recent, -> { order('date_time DESC') }
  scope :before_time, ->(date) { where('date_time <= ?', date) }
  scope :between_times_with_date_time, ->(start_date, end_date) { where('date_time >= ? AND date_time <= ?', start_date, end_date) }

  before_save do
    self.date = self.date_time
    self.count = self.contribution.to_s.scan(/,/).size
  end

  after_save do
    Rails.cache.delete "#{Contribution::KEY}_#{user_id}_#{Time.now.to_s(:date_consec)}"
  end

  class << self
    def collect_by_event(event)
      return if [ Event::CREATED, Event::MERGED ].exclude?(event.action)
      return if [ 'Ticket', 'PullRequest' ].exclude?(event.target_type)
      return if event.author.blank? || event.repo.blank?

      date = event.created_at&.to_date.to_s
      contribution = self.find_or_initialize_by(user_id: event.author_id, date_time: date)
      contribution_raw = contribution.contribution
      contribution_raw = "#{contribution_raw},pid:#{event.repo_id}:#{event.repo.public_state_name}:action:#{event.action}:#{event.target_type}:#{event.target_id}"
      contribution.update(contribution: contribution_raw) rescue nil
    end
  end

  # Return:
  #   {
  #     repos: [repo_ids],
  #     commits: { repo_id: commit_count },
  #     tickets: { action_name: [ticket_ids] },
  #     pull_requests: { action_name: [pull_request_ids] }
  #   }
  # Example:
  #   {
  #     repos: ['1', '2', '3'],
  #     commits: {
  #       '1': { nil: 1, dev: 2 }
  #     },
  #     tickets: {
  #       created: ['4', 5']
  #     },
  #     pull_requests: {
  #       merged: ['1', '2'],
  #       created: ['1', '2', '3']
  #     }
  #   }
  #
  def extract_detail
    @detail   ||= begin
      detail    = {}
      raws      = contribution.split(',')[1..-1]
      return detail unless raws.present?
      raws.each do |raw|
        next if raw !~ Gitskiff::Regex.contribution_raw_regx
        repo_id       = $~[:p_id]
        target_type      = $~[:target_type].to_s.underscore.pluralize.to_sym
        target_id        = $~[:target_id]
        action           = $~[:action]
        ref              = $~[:ref]
        action_name      = case action.to_i
                           when Event::CREATED then :created
                           when Event::MERGED then :merged
                           when Event::PUSHED then :pushed
                           end

        detail[:repos] ||= []
        detail[:repos].push(repo_id)

        detail[target_type] ||= {}
        if target_type == :commits
          detail[target_type][repo_id] ||= {}
          detail[target_type][repo_id][ref] ||= 0
          detail[target_type][repo_id][ref] += 1
        elsif target_type.present?
          detail[target_type][action_name] ||= []
          detail[target_type][action_name].push(target_id.to_i)
        end
      end
      detail
    end
  end

  def repos
    @repos ||= Repo.where(id: extract_detail[:repos]) if extract_detail[:repos].present?
  end

  def tickets
    @tickets ||= begin
      ticket_ids = extract_detail[:tickets].values.flatten
      Ticket.where(id: ticket_ids)
    end if extract_detail[:tickets].present?
  end

  def pull_requests
    @pull_requests ||= begin
      pull_request_ids = extract_detail[:pull_requests].values.flatten
      PullRequest.where(id: pull_request_ids)
    end if extract_detail[:pull_requests].present?
  end
end
