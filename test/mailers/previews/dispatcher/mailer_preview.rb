# frozen_string_literal: true

# Preview notification mails at /rails/mailers/dispatcher/mailer (development only).
# Payloads are hand-written but run through the real presenters, so previews match
# what the email channel actually sends.
module Dispatcher
  class MailerPreview < ActionMailer::Preview
    def ticket_assigned
      deliver('ticket.assigned', subject: ticket_subject)
    end

    def comment_created
      deliver('comment.created', subject: {
        'body'         => "Looks good overall.\n\nCould you add a test for the empty-branch case?",
        'target_type'  => 'PullRequest',
        'target_iid'   => 4,
        'target_title' => 'Add language detection cache',
        'repo'         => repo,
        'url'          => "#{base_url}/openai/test-lang-id/pulls/4#note_1"
      })
    end

    def pull_request_review_requested
      deliver('pull_request.review_requested', subject: pr_subject)
    end

    def pull_request_merged
      deliver('pull_request.merged', subject: pr_subject.merge('state' => 'merged'))
    end

    def team_member_added
      deliver('team.member_added', subject: {
        'member_user' => { 'name' => recipient.name, 'username' => recipient.username },
        'url'         => "#{base_url}/openai"
      })
    end

    def system_access_token_created
      deliver('system.access_token_created', subject: {})
    end

    # No dedicated template: falls back to the generic event_notification
    def generic
      deliver('ticket.state_changed', subject: ticket_subject.merge('state_name' => 'In review'))
    end

    private

    def deliver(event_key, subject:)
      payload = {
        'event'    => event_key,
        'actor'    => { 'name' => 'Preview Actor', 'username' => 'preview', 'url' => "#{base_url}/preview" },
        'team'     => { 'name' => 'openai', 'url' => "#{base_url}/openai" },
        'subject'  => subject,
        'metadata' => {}
      }
      Dispatcher::Mailer.with(
        recipient:    recipient,
        presentation: Dispatcher::Router.build_presentation(payload),
        event_key:
      ).event_notification
    end

    def recipient = User.first

    def base_url = Settings.gitskiff.url.chomp('/')

    def repo = { 'name' => 'test-lang-id', 'name_with_namespace' => 'openai/test-lang-id' }

    def ticket_subject
      {
        'ident'      => 'OPENAI-12',
        'title'      => 'Language detection misses .rbs files',
        'type_name'  => 'Bug',
        'state_name' => 'Todo',
        'assignee'   => { 'name' => recipient.name },
        'url'        => "#{base_url}/openai/tickets/OPENAI-12"
      }
    end

    def pr_subject
      {
        'iid'           => 4,
        'title'         => 'Add language detection cache',
        'state'         => 'open',
        'source_branch' => 'feature/lang-cache',
        'target_branch' => 'main',
        'repo'          => repo,
        'url'           => "#{base_url}/openai/test-lang-id/pulls/4"
      }
    end
  end
end
