module TicketViews
  class UpdateServiceError < StandardError; end

  class UpdateService < Service::Base
    include BaseService

    attr_reader :team, :current_user, :condition_category, :filter_type
    attr_accessor :view, :skip_sync

    def initialize(team, current_user, condition_category, view)
      @team               = team
      @current_user       = current_user
      @condition_category = condition_category
      @view               = view
      @filter_type        = 'TicketView'
    end

    def call(options = {})
      ServiceResponse.rescue_response do |rtn|
        rtn.payload = execute!(options)
        rtn.message = 'Update successful'
      end
    end

    def execute!(options = {})
      unless TicketView.where(team_id: team.id, id: view.id, type_category: options[:type_category].to_i).exists?
        raise UpdateServiceError, 'Related view not found'
      end

      if view_exists?(options)
        raise UpdateServiceError, 'A view with the same name already exists'
      end

      view_params        = options.slice(:title, :visibility, :display_type, :mode, :sort_field, :sort_direction, :custom_field_id)
      conditions_params  = options[:filter_conditions]

      if conditions_params.present?
        if condition_category == 'ticket'
          check_ticket_conditions!(conditions_params)
        else
          raise UpdateServiceError, 'Unsupported query type'
        end
      end

      if conditions_params.is_a?(Array)
        if conditions_params.size > TicketViewCondition::MAX_COUNT
          raise UpdateServiceError, 'Support for up to 20 filtering conditions'
        end
        conditions_params = remove_duplicate!(format_conditions!(conditions_params))
        create_params, delete_ids = analysis_conditions_params(conditions_params)
      else
        create_params = delete_ids = []
      end

      ActiveRecord::Base.transaction do
        view.update!(view_params.compact) if view_params.present?

        if delete_ids.present?
          cond_scope = view.conditions
          cond_scope = delete_ids == 'all' ? cond_scope : cond_scope.where(id: delete_ids)
          cond_scope.delete_all
        end

        if create_params.present?
          create_params.each do |con|
            view.conditions.create!(
              logic:      TicketViewCondition::AND,
              property:   con[:property],
              value:      con[:value],
              field_id:   con[:field_id].to_i,
              field_type: con[:field_type].to_s,
              comparator: con[:comparator]
            )
          end
        end
      end

      if create_params.present? || delete_ids.present? || view_params.present?
        sync_for_type_category(view, conditions_params, view_params, conditions_params.is_a?(Array))
      end

      view
    end

    private

    def sync_for_type_category(view, conditions_params, view_params, exists_con)
      return if skip_sync
      return if view.blank? || view.type_category.to_i > 0

      sync_views = TicketView.where(
        team_id:    view.team_id,
        creator_id: view.creator_id,
        type_category: TicketType::TICKET_TYPE_MAPS.values.uniq
      )

      all_delete_ids    = []
      all_new_conditions = []

      sync_views.each do |sv|
        c_params, d_ids = exists_con ? analysis_conditions_params(conditions_params, sv) : [ [], [] ]
        all_delete_ids += d_ids
        c_params.each do |con|
          all_new_conditions << {
            ticket_view_id: sv.id,
            logic:          TicketViewCondition::AND,
            property:       con[:property],
            value:          con[:value],
            field_id:       con[:field_id].to_i,
            field_type:     con[:field_type].to_s,
            comparator:     con[:comparator]
          }
        end
      end

      sync_views.update_all(view_params.compact) if view_params.present?
      TicketViewCondition.where(ticket_view_id: sync_views.ids, id: all_delete_ids).delete_all if all_delete_ids.present?
      TicketViewCondition.insert_all!(all_new_conditions) if all_new_conditions.present?
    rescue => ex
      # use sentry here
    end

    def analysis_conditions_params(conditions_params = nil, sync_view = nil)
      return [ nil, 'all' ] if conditions_params.blank?

      target         = sync_view || view
      exists         = target.conditions.as_json
      key_proc       = ->(con) {
        con = con.symbolize_keys
        "#{con[:logic].presence || TicketViewCondition::AND}#{con[:comparator]}#{con[:property]}#{con[:value]}#{con[:field_id].to_i}"
      }

      incoming       = conditions_params.index_by(&key_proc)
      existing       = exists.index_by(&key_proc)

      create_keys    = incoming.keys - existing.keys
      delete_keys    = existing.keys - incoming.keys

      create_params  = create_keys.map { |k| incoming[k]&.symbolize_keys }.compact.uniq
      delete_ids     = delete_keys.map { |k| existing[k]&.dig('id') }.compact.uniq

      [ create_params, delete_ids ]
    end

    def view_exists?(options)
      return false if options[:title].blank? && options[:visibility].blank?
      return false if options[:title].strip_emoji == view.title && options[:visibility] == view.visibility

      check = {
        team_id:              team.id,
        type_category: options[:type_category].to_i,
        visibility:           options[:visibility].presence || view.visibility,
        title:                options[:title].strip_emoji
      }
      check[:creator_id] = view.creator_id if options[:visibility] == 'private' && options[:visibility] != view.visibility

      TicketView.where(check).exists?
    end
  end
end
