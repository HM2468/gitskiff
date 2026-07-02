module TicketViews
  class CreateServiceError < StandardError; end

  class CreateService < Service::Base
    include BaseService

    attr_reader :team, :filter_type, :current_user, :condition_category
    attr_accessor :skip_sync

    def initialize(team, current_user, filter_type, condition_category)
      @team             = team
      @current_user     = current_user
      @filter_type      = filter_type
      @condition_category = condition_category

      raise CreateServiceError, 'Incorrect type' unless %w[TicketView].include?(filter_type)
    end

    def call(options = {})
      ServiceResponse.rescue_response do |rtn|
        rtn.payload = execute!(options)
        rtn.message = 'Created successfully'
      end
    end

    def execute!(options = {})
      return if options.blank?
      options = options.symbolize_keys

      if condition_category == 'ticket'
        check_ticket_conditions!(options[:filter_conditions])
      else
        raise CreateServiceError, 'Unsupported query type'
      end

      if options[:filter_conditions]&.size.to_i > TicketViewCondition::MAX_COUNT
        raise CreateServiceError, 'Support for up to 20 filtering conditions'
      end

      conditions = format_conditions!(options[:filter_conditions])
      conditions = remove_duplicate!(conditions)

      view = ActiveRecord::Base.transaction do
        view = create_view!(options.slice(:title, :visibility, :type_category, :display_type, :mode, :sort_field, :sort_direction, :custom_field_id))
        create_conditions!(view, conditions)
        view
      end

      sync_for_type_category(view, conditions, options)
      view
    end

    private

    def sync_for_type_category(view, conditions, options)
      return if skip_sync
      return if view.blank? || view.type_category.to_i > 0

      base_params = view.slice(:team_id, :title, :visibility, :creator_id, :display_type, :mode, :sort_field, :sort_direction, :custom_field_id)
      TicketType::TICKET_TYPE_CATEGORY_MAPS.values.uniq.each do |category_int|
        ActiveRecord::Base.transaction do
          _view = create_view!(base_params.merge(type_category: category_int))
          create_conditions!(_view, conditions)
        end
      rescue => ex
        # use sentry here
      end
    end

    def create_view!(params)
      unless TicketView.visibilities.key?(params[:visibility].to_s) && params[:visibility].to_s != 'system_default'
        raise CreateServiceError, 'Unsupported visibility setting'
      end

      TicketView.create!(
        team_id:              team.id,
        title:                params[:title],
        visibility:           params[:visibility],
        creator_id:           current_user.id,
        type_category: params[:type_category].to_i,
        display_type:         params[:display_type],
        mode:                 params[:mode],
        sort_field:           params[:sort_field],
        sort_direction:       params[:sort_direction],
        custom_field_id:      params[:custom_field_id].to_i
      )
    end

    def create_conditions!(view, conditions)
      return if conditions.blank?

      conditions.each do |con|
        con = con.symbolize_keys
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
end
