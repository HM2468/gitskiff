# frozen_string_literal: true

class Teams::AfterCreateService < ApplicationService
  attr_reader :team_id, :team, :team_owner, :tickets_id_map, :scrum_sprint_id_map, :scrum_version_id_map,
              :doc_id_map

  def self.call(team_id)
    new(team_id).execute
  end

  def initialize(team_id)
    @team_id = team_id
    @team = Team.find(team_id)
    @team_owner = @team.admin_user
    @tickets_id_map = {}
    @scrum_sprint_id_map = {}
    @scrum_version_id_map = {}
    @doc_id_map = {}
  end

  def execute
    Notify.delay.new_team(team)
    repo_params = team_repo_params
    project_params = team_project_params
    init_tickets_params = team_init_tickets

    create_default_labels
    create_demo_wiki
  end

  private

  def create_default_labels
    Label::DEFAULT_LABEL.values.each do |default_label|
      labels = team.labels
      labels.create(default_label) if labels.where(default_label).blank?
    end
  end

  def create_project!(repo, project_params)
    project = team.projects.new(project_params)
    project.author = team_owner
    project.assignee = team_owner
    project.is_default = true
    project.save!
    project.project_repo_refs.create(repo_id: repo.id)
    project
  end

  def create_scrum_sprint!(project, scrum_sprint_params)
    scrum_sprint_params.each do |params|
      scrum_sprint = project.scrum_sprints.create!(params.slice(:title, :assignee_id, :creator_id, :team_id, :started_at, :finished_at, :time_scale, :description))
      directory = team.doc_directories.create(project_id: scrum_sprint.project_id)
      file_params = {
        scrum_sprint_id: scrum_sprint.id,
        file_type: directory.class.name,
        file_id: directory.id,
        project_id: directory.project_id,
        name: scrum_sprint.title,
        parent_id: 0,
        public: DocNode::READ_AND_NO_AUTH,
        creator_id: scrum_sprint.creator_id,
        team_id: team.id
      }
      dir = scrum_sprint.create_directory!(file_params)
      scrum_sprint.update(doc_node_id: dir.id)
      ScrumSprintWorker.perform_async(:initialize_sprint_doc, scrum_sprint.id)
      scrum_sprint_id_map[params[:id]] = scrum_sprint.id
    end
  end

  def create_scrum_scrum_doc!(project, scrum_sprint_doc_params)
    scrum_sprint_doc_params.each do |params|
      scrum_sprint_id = scrum_sprint_id_map[params[:scrum_sprint_id]]
      next unless scrum_sprint_id.present?

      scrum_sprint = ScrumSprint.find_by(id: scrum_sprint_id)
      next unless scrum_sprint

      dir = scrum_sprint.directory
      next unless dir.present?

      options = {
        scrum_sprint_id:,
        project_id: project.id,
        creator_id: team_owner.id,
        auth: DocNode::READ_AND_NO_AUTH,
        name: params[:name],
        path: DocNode.generate_path(params[:name].dup, team),
        parent_id: dir.id
      }

      doc_node = Wikis::DocsService.new(team, team_owner, options).create_sprint_demo_doc
      doc_id_map[params[:id]] = doc_node.id
    end
  end

  def create_scrum_version!(project, scrum_version_params)
    scrum_version_params.each do |params|
      ActiveRecord::Base.transaction do
        scrum_version = project.scrum_versions.create!(params.slice(:number, :title, :assignee_id, :creator_id, :team_id, :plan_released_at, :description))
        scrum_version.initialize_stage
        scrum_version_id_map[params[:id]] = scrum_version.id
      end
    end
  end

  def create_ent_init_tickets(tickets_params, project, repo, demo_label)
    tickets_params.each do |ticket_info|
      next if team.tickets.find_by_title(ticket_info[:title])
      attrs = ticket_info.slice(:title, :description, :ticket_state_id, :plan_started_at, :deadline, :priority, :branch)
      ticket = team.tickets.new(attrs)
      if ticket_info[:ticket_type_category]
        ticket.ticket_type = team.ticket_types.find_by(category: ticket_info[:ticket_type_category])
      end

      ticket.author = team_owner
      ticket.source = 'system-team'
      ticket.updated_by = team_owner
      ticket.assignee = team_owner
      ticket.project = project
      ticket.repo = repo

      if ticket.save
        ticket.label_ticket_refs.create(updated_by: ticket.updated_by, label_id: demo_label.id)
        tickets_id_map[ticket_info[:id]] = ticket.id
        update_attrs = {}
        if ticket_info[:parent_id].present?
          update_attrs[:parent_id] = tickets_id_map[ticket_info[:parent_id]]
          update_attrs[:root_id] = tickets_id_map[ticket_info[:root_id]]
        end

        if ticket_info[:scrum_sprint_id].present?
          update_attrs[:scrum_sprint_id] = scrum_sprint_id_map[ticket_info[:scrum_sprint_id]]
        end

        if ticket_info[:scrum_version_id].present?
          update_attrs[:scrum_version_id] = scrum_version_id_map[ticket_info[:scrum_version_id]]
        end

        if update_attrs.present?
          ticket.update_columns(update_attrs)
        end

        if ticket_info[:related_ticket_id].present?
          link_ticket = team.tickets.find_by(id: tickets_id_map[ticket_info[:related_ticket_id]])
          ticket.two_way_link_to_ticket(link_ticket, team_owner, 'normal', 'none') if link_ticket.present?
        end

        if doc_node_id = doc_id_map[ticket_info[:doc_node_id]]
          ticket_doc_node_ref = ticket.ticket_doc_node_refs.new(team_id: team.id, doc_node_id:)
          ticket_doc_node_ref.updated_by = current_user
          ticket_doc_node_ref.save!
        end
      end
    end
  end

  def create_demo_wiki
    team_doc_params = {
      name: '[Sample Data] Document Hub guide, sharing work knowledge, protecting important file security with configurable permissions',
      path: 'shiliwendang_1',
      project_id: 0,
      creator_id: team_owner.id,
      auth: DocNode::WRITE_AND_NO_AUTH
    }
    Wikis::DocsService.new(team, team_owner, team_doc_params).create_sample_doc
  end

  def team_repo_params
    {
      repo: {
        name: 'Sample repository-Test repository',
        path: 'sample_repository',
        description: 'Please fill in the readme to learn how to configure the repository to match the work requirements. (This repository is a sample repository and can be safely deleted)',
        team_id: team.id,
        namespace_path: team.path,
        public: 'internal',
        template_id: 26712810
      },
      demo_repo: true
    }
  end

  def team_project_params
    {
      category: Project::SCRUM,
      name: '[Example Repo]Agile development example repo',
      description: "#{'This is an automatically created sample repo, you can delete it if you don\'t need it'}"
    }
  end

  def scrum_sprint_params
    [
      {
        id: 1,
        title: 'Company space capacity has exceeded the quota and cannot be operated!',
        assignee_id: team_owner.id,
        creator_id: team_owner.id,
        team_id: team.id,
        started_at: Time.current,
        finished_at: Time.current + 2.weeks,
        time_scale: 240 * 3600,
        description: 'Fixing defects and implementing multi-person collaborative ordering function in WeChat mini project online ordering system'
      },
      {
        id: 2,
        title: '[Sample Data]Sprint2: Self-service invoicing function development',
        assignee_id: team_owner.id,
        creator_id: team_owner.id,
        team_id: team.id,
        started_at: Time.current,
        finished_at: Time.current + 4.weeks,
        time_scale: 240 * 3600,
        description: 'The mini project supports users to self-invoice, and the background needs to add an invoice management system'
      }
    ]
  end

  def scrum_sprint_doc_params
    [
      {
        id: 1,
        scrum_sprint_id: 1,
        name: '[Example Data]Multi-person ordering PRD'
      },
      {
        id: 2,
        scrum_sprint_id: 2,
        name: '[Example Data]Self-service invoicing PRD'
      }
    ]
  end

  def scrum_version_params
    [
      {
        id: 1,
        number: '1.1',
        title: '[Example Data]Collaborative ordering function launched',
        assignee_id: team_owner.id,
        creator_id: team_owner.id,
        team_id: team.id,
        plan_released_at: Time.current + 2.weeks,
        description: 'Fixing defects and implementing multi-person collaborative ordering function in WeChat mini project online ordering system'
      },
      {
        id: 2,
        number: '1.2',
        title: '[Example Data]Self-service invoicing function launched',
        assignee_id: team_owner.id,
        creator_id: team_owner.id,
        team_id: team.id,
        plan_released_at: Time.current + 4.weeks,
        description: 'Support users to self-service invoicing, the background needs to add an invoice management system'
      }
    ]
  end

  def team_init_tickets
    state_titles = [
      TicketState::BACKLOG_TITLE,
      TicketState::FEATURE_STATE_TITLES[:doing],
      TicketState::FEATURE_STATE_TITLES[:done],
      TicketState::BUG_STATE_TITLES[:confirmed],
      TicketState::BUG_STATE_TITLES[:fixed],
      TicketState::BUG_STATE_TITLES[:fix]
    ]
    ticket_states = team.ticket_states.where(title: state_titles).select(:id, :title).index_by(&:title)
    now = Time.current
    two_weeks_later = now + 2.weeks
    four_weeks_later = now + 4.weeks
    [
      {
        id: 1,
        title: '"[Example Requirement] Support simultaneous ordering by multiple people"',
        description: 'I need the multi-person ordering function so that everyone can order their favorite dishes at a multi-person gathering',
        ticket_state_id: ticket_states[TicketState::FEATURE_STATE_TITLES[:doing]].id,
        plan_started_at: now,
        deadline: two_weeks_later,
        ticket_type_category: TicketType::FEATURE,
        priority: Ticket::Priority_Critical,
        scrum_sprint_id: 1,
        scrum_version_id: 1,
        branch: 'refs/heads/master',
        doc_node_id: 1
      },
      {
        id: 2,
        title: '"[Example Requirement] Support multiple people joining the order by scanning"',
        description: 'Support a multi-person scanning system that can enter the same table at the same time and display how many users are currently online',
        ticket_state_id: ticket_states[TicketState::FEATURE_STATE_TITLES[:done]].id,
        plan_started_at: now,
        deadline: two_weeks_later,
        ticket_type_category: TicketType::FEATURE,
        priority: Ticket::Priority_Critical,
        scrum_sprint_id: 1,
        scrum_version_id: 1,
        branch: 'refs/heads/develop',
        parent_id: 1,
        root_id: 1,
        doc_node_id: 1
      },
      {
        id: 3,
        title: "#{'"[Example Requirement] Support editing others\'\' dish information"'}",
        description: 'Support editing the quantity of dishes added by others, support deleting dishes added by others',
        ticket_state_id: ticket_states[TicketState::FEATURE_STATE_TITLES[:doing]].id,
        plan_started_at: now,
        deadline: two_weeks_later,
        ticket_type_category: TicketType::FEATURE,
        priority: Ticket::Priority_Critical,
        scrum_sprint_id: 1,
        scrum_version_id: 1,
        branch: 'refs/heads/develop',
        parent_id: 1,
        root_id: 1,
        doc_node_id: 1
      },
      {
        id: 4,
        title: '"[Example Requirement] Continue ordering after submitting the order"',
        description: 'After the user submits the order, other users can continue to add tickets',
        ticket_state_id: ticket_states[TicketState::FEATURE_STATE_TITLES[:doing]].id,
        plan_started_at: now,
        deadline: two_weeks_later,
        ticket_type_category: TicketType::FEATURE,
        priority: Ticket::Priority_Critical,
        scrum_sprint_id: 1,
        scrum_version_id: 1,
        branch: 'refs/heads/develop',
        parent_id: 1,
        root_id: 1,
        doc_node_id: 1
      },
      {
        id: 5,
        title: 'Support for liking dishes other than options',
        description: 'After a user adds a dish, all users can like the dish in the list',
        ticket_state_id: ticket_states[TicketState::FEATURE_STATE_TITLES[:doing]].id,
        plan_started_at: now,
        deadline: two_weeks_later,
        ticket_type_category: TicketType::FEATURE,
        priority: Ticket::Priority_Major,
        scrum_sprint_id: 1,
        scrum_version_id: 1,
        branch: 'refs/heads/develop',
        parent_id: 1,
        root_id: 1,
        doc_node_id: 1
      },
      {
        id: 6,
        title: '[Example Defect] After multiple people enter the system, there is a possibility of duplicate commits of dishes',
        description: 'Expected result: users can view dishes normally',
        ticket_state_id: ticket_states[TicketState::BUG_STATE_TITLES[:fixed]].id,
        plan_started_at: now,
        deadline: two_weeks_later,
        ticket_type_category: TicketType::BUG,
        priority: Ticket::Priority_Major,
        scrum_sprint_id: 1,
        scrum_version_id: 1,
        branch: 'refs/heads/develop',
        related_ticket_id: 1
      },
      {
        id: 7,
        title: '[Example Defect] After multiple people enter the system, there is a possibility of duplicate commits of dishes',
        description: 'Expected effect: the order can only be paid once',
        ticket_state_id: ticket_states[TicketState::BUG_STATE_TITLES[:fix]].id,
        plan_started_at: now,
        deadline: two_weeks_later,
        ticket_type_category: TicketType::BUG,
        priority: Ticket::Priority_Critical,
        scrum_sprint_id: 1,
        scrum_version_id: 1,
        branch: 'refs/heads/develop',
        related_ticket_id: 1
      },
      {
        id: 8,
        title: '[Example Defect] After multiple people enter the system, there is a possibility of duplicate commits of dishes',
        description: 'Expected effect: dishes should be submitted normally according to user operations',
        ticket_state_id: ticket_states[TicketState::BUG_STATE_TITLES[:fix]].id,
        plan_started_at: now,
        deadline: two_weeks_later,
        ticket_type_category: TicketType::BUG,
        priority: Ticket::Priority_Critical,
        scrum_sprint_id: 1,
        scrum_version_id: 1,
        branch: 'refs/heads/develop',
        related_ticket_id: 1
      },
      {
        id: 9,
        title: '"[Example Ticket] Test case writing for multi-person ordering"',
        description: 'Write Sprint1: Online ordering system optimization related test cases',
        ticket_state_id: ticket_states[TicketState::FEATURE_STATE_TITLES[:done]].id,
        plan_started_at: now,
        deadline: two_weeks_later,
        ticket_type_category: TicketType::TASK,
        priority: Ticket::Priority_Critical,
        scrum_sprint_id: 1,
        scrum_version_id: 1,
        parent_id: 1,
        root_id: 1,
        doc_node_id: 1
      },
      {
        id: 10,
        title: '[Example Ticket]Multi-person ordering test ticket',
        description: 'Execute Sprint1: Online ordering system optimization related test plan',
        ticket_state_id: ticket_states[TicketState::FEATURE_STATE_TITLES[:doing]].id,
        plan_started_at: now,
        deadline: two_weeks_later,
        ticket_type_category: TicketType::TASK,
        priority: Ticket::Priority_Critical,
        scrum_sprint_id: 1,
        scrum_version_id: 1,
        parent_id: 1,
        root_id: 1,
        related_ticket_id: 9
      },
      {
        id: 11,
        title: '[Sample Ticket]Front-end ticket: Display the number of people ordering',
        description: '',
        ticket_state_id: ticket_states[TicketState::FEATURE_STATE_TITLES[:done]].id,
        plan_started_at: now,
        deadline: two_weeks_later,
        ticket_type_category: TicketType::TASK,
        priority: Ticket::Priority_Critical,
        scrum_sprint_id: 1,
        scrum_version_id: 1,
        branch: 'refs/heads/develop',
        parent_id: 2,
        root_id: 1
      },
      {
        id: 12,
        title: '[Sample Ticket]Back-end ticket: Multiple people ordering interface',
        description: '',
        ticket_state_id: ticket_states[TicketState::FEATURE_STATE_TITLES[:done]].id,
        plan_started_at: now,
        deadline: two_weeks_later,
        ticket_type_category: TicketType::TASK,
        priority: Ticket::Priority_Critical,
        scrum_sprint_id: 1,
        scrum_version_id: 1,
        branch: 'refs/heads/develop',
        parent_id: 2,
        root_id: 1
      },
      {
        id: 13,
        title: '[Sample Ticket]Back-end ticket: Edit dish interface',
        description: '',
        ticket_state_id: ticket_states[TicketState::FEATURE_STATE_TITLES[:doing]].id,
        plan_started_at: now,
        deadline: two_weeks_later,
        ticket_type_category: TicketType::TASK,
        priority: Ticket::Priority_Critical,
        scrum_sprint_id: 1,
        scrum_version_id: 1,
        branch: 'refs/heads/develop',
        parent_id: 3,
        root_id: 1
      },
      {
        id: 14,
        title: '[Sample Ticket]Back-end ticket: Delete dish interface',
        description: '',
        ticket_state_id: ticket_states[TicketState::FEATURE_STATE_TITLES[:doing]].id,
        plan_started_at: now,
        deadline: two_weeks_later,
        ticket_type_category: TicketType::TASK,
        priority: Ticket::Priority_Critical,
        scrum_sprint_id: 1,
        scrum_version_id: 1,
        branch: 'refs/heads/develop',
        parent_id: 3,
        root_id: 1
      },
      {
        id: 15,
        title: '[Sample Ticket]Front-end ticket: Modify jump logic',
        description: '',
        ticket_state_id: ticket_states[TicketState::FEATURE_STATE_TITLES[:doing]].id,
        plan_started_at: now,
        deadline: two_weeks_later,
        ticket_type_category: TicketType::TASK,
        priority: Ticket::Priority_Critical,
        scrum_sprint_id: 1,
        scrum_version_id: 1,
        branch: 'refs/heads/develop',
        parent_id: 4,
        root_id: 1
      },
      {
        id: 16,
        title: '[Sample Ticket]Back-end ticket: Submit order interface',
        description: 'I need the multi-person ordering function so that everyone can order their favorite dishes at a multi-person gathering',
        ticket_state_id: ticket_states[TicketState::FEATURE_STATE_TITLES[:doing]].id,
        plan_started_at: now,
        deadline: two_weeks_later,
        ticket_type_category: TicketType::TASK,
        priority: Ticket::Priority_Critical,
        scrum_sprint_id: 1,
        scrum_version_id: 1,
        branch: 'refs/heads/develop',
        parent_id: 4,
        root_id: 1
      },
      {
        id: 17,
        title: '[Sample Ticket]Front-end ticket: Like function development',
        description: 'I need the multi-person ordering function so that everyone can order their favorite dishes at a multi-person gathering',
        ticket_state_id: ticket_states[TicketState::BACKLOG_TITLE].id,
        plan_started_at: now,
        deadline: two_weeks_later,
        ticket_type_category: TicketType::TASK,
        priority: Ticket::Priority_Major,
        scrum_sprint_id: 1,
        scrum_version_id: 1,
        branch: 'refs/heads/develop',
        parent_id: 5,
        root_id: 1
      },
      {
        id: 18,
        title: '[Sample Ticket]Backend ticket: Dish Like API',
        description: 'I need the multi-person ordering function so that everyone can order their favorite dishes at a multi-person gathering',
        ticket_state_id: ticket_states[TicketState::BACKLOG_TITLE].id,
        plan_started_at: now,
        deadline: two_weeks_later,
        ticket_type_category: TicketType::TASK,
        priority: Ticket::Priority_Major,
        scrum_sprint_id: 1,
        scrum_version_id: 1,
        branch: 'refs/heads/develop',
        parent_id: 5,
        root_id: 1
      },
      {
        id: 19,
        title: '[Example Requirement]Support users to self-invoice in mini project',
        description: 'I need a self-service invoicing feature so that I can complete the payment and invoicing process directly on the mini project after finishing my meal',
        ticket_state_id: ticket_states[TicketState::BACKLOG_TITLE].id,
        plan_started_at: two_weeks_later,
        deadline: four_weeks_later,
        ticket_type_category: TicketType::FEATURE,
        priority: Ticket::Priority_Critical,
        scrum_sprint_id: 2,
        scrum_version_id: 2,
        branch: 'refs/heads/master',
        doc_node_id: 2
      },
      {
        id: 20,
        title: '[Sample Requirement]Support Self-Service Invoice Application After Payment',
        description: 'Support direct application for invoicing after payment, or apply for invoicing in the order list',
        ticket_state_id: ticket_states[TicketState::BACKLOG_TITLE].id,
        plan_started_at: two_weeks_later,
        deadline: four_weeks_later,
        ticket_type_category: TicketType::FEATURE,
        priority: Ticket::Priority_Critical,
        scrum_sprint_id: 2,
        scrum_version_id: 2,
        branch: 'refs/heads/develop',
        parent_id: 19,
        root_id: 19,
        doc_node_id: 2
      },
      {
        id: 21,
        title: '[Example Requirement]Order page supports viewing invoicing progress',
        description: 'After applying for invoicing, you can check the invoicing progress on the order page',
        ticket_state_id: ticket_states[TicketState::BACKLOG_TITLE].id,
        plan_started_at: two_weeks_later,
        deadline: four_weeks_later,
        ticket_type_category: TicketType::FEATURE,
        priority: Ticket::Priority_Major,
        scrum_sprint_id: 2,
        scrum_version_id: 2,
        branch: 'refs/heads/develop',
        parent_id: 19,
        root_id: 19,
        doc_node_id: 2
      },
      {
        id: 22,
        title: '[Sample Requirement] Support changing invoice information before completing invoicing',
        description: 'Support changing invoice information before formal invoicing. Note: Once it enters the invoicing process, it cannot be changed.',
        ticket_state_id: ticket_states[TicketState::BACKLOG_TITLE].id,
        plan_started_at: two_weeks_later,
        deadline: four_weeks_later,
        ticket_type_category: TicketType::FEATURE,
        priority: Ticket::Priority_Critical,
        scrum_sprint_id: 2,
        scrum_version_id: 2,
        branch: 'refs/heads/develop',
        parent_id: 19,
        root_id: 19,
        doc_node_id: 2
      },
      {
        id: 23,
        title: '[Example Requirement]Support sending invoice to email after invoicing is completed',
        description: "#{'After invoicing is completed, PDF format invoices can be sent to the user\'s designated email, and can be sent multiple times'}",
        ticket_state_id: ticket_states[TicketState::BACKLOG_TITLE].id,
        plan_started_at: two_weeks_later,
        deadline: four_weeks_later,
        ticket_type_category: TicketType::FEATURE,
        priority: Ticket::Priority_Critical,
        scrum_sprint_id: 2,
        scrum_version_id: 2,
        branch: 'refs/heads/develop',
        parent_id: 19,
        root_id: 19,
        doc_node_id: 2
      },
      {
        id: 24,
        title: '[Example Requirement]Backend supports invoice review pass function',
        description: 'Backend adds the function of approving invoices, and after approval, it will automatically enter the invoicing process',
        ticket_state_id: ticket_states[TicketState::FEATURE_STATE_TITLES[:doing]].id,
        plan_started_at: two_weeks_later,
        deadline: four_weeks_later,
        ticket_type_category: TicketType::FEATURE,
        priority: Ticket::Priority_Critical,
        scrum_sprint_id: 2,
        scrum_version_id: 2,
        branch: 'refs/heads/develop',
        parent_id: 19,
        root_id: 19,
        doc_node_id: 2
      },
      {
        id: 25,
        title: '[Example Defect] Occasionally encounter invoice amount error when manually invoicing',
        description: 'I need the multi-person ordering function so that everyone can order their favorite dishes at a multi-person gathering',
        ticket_state_id: ticket_states[TicketState::BUG_STATE_TITLES[:confirmed]].id,
        plan_started_at: two_weeks_later,
        deadline: four_weeks_later,
        ticket_type_category: TicketType::BUG,
        priority: Ticket::Priority_Critical,
        scrum_sprint_id: 2,
        scrum_version_id: 2,
        branch: 'refs/heads/develop',
        related_ticket_id: 19
      }
    ]
  end
end
