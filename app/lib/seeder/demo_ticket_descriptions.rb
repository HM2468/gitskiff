# frozen_string_literal: true

module Seeder
  # Shared by installation seeds and the optional documentation demo importer.
  # Keep the original links and examples, then add a realistic work brief.
  class DemoTicketDescriptions
    DETAILS = {
      'Ticket types, fields and sub-tickets' => <<~MD,
        ## Implementation walkthrough

        Use this feature as the parent for a small onboarding improvement. Start
        by comparing the fields on a Feature with those on a Bug or Question.
        Explain which information belongs in the description and which belongs
        in a structured field. Keep the story point estimate visible so reviewers
        can understand the intended size of the work.

        Open the linked child Chore and check its parent breadcrumb. Describe how
        its completion contributes to the parent feature, without assuming that
        finishing a child automatically finishes the parent. Include an example
        of a useful child task with a clear owner and an independently verifiable
        outcome. Capture any confusing terminology for a follow-up documentation
        improvement rather than changing shared ticket settings during the tour.
      MD
      'States, priorities and deadlines' => <<~MD,
        ## Reproduction and expected outcome

        Imagine that a release blocker has been reported just before the sprint
        ends. The team needs to distinguish urgency from progress: a high priority
        explains why work matters, while the state explains what is happening.
        Record the starting state, the selected priority, and the deadline before
        trying a change. Use this sample ticket rather than an unrelated project.

        Move the item into an active state and check that the list and detail page
        agree. Inspect the sprint summary after returning to the overview. Explain
        the difference between a deadline passing and a ticket being completed.
        If the observed result differs from expectations, record the exact steps
        and visible labels so another teammate can reproduce the discrepancy.
      MD
      'Mentions, references and labels' => <<~MD,
        ## Collaboration scenario

        Use this issue to coordinate a documentation change involving more than
        one teammate. Write a concise comment explaining the decision needed,
        mention the person who can answer, and reference the related feature.
        Keep the request specific enough that the recipient can respond without
        searching through several unrelated conversations. Avoid mentioning the
        entire team when one person can resolve the question.

        Follow the rendered ticket reference and confirm that it opens the
        expected item. Compare the visible label with the team's label list and
        explain why a label complements, rather than replaces, the ticket type.
        When the conversation reaches a decision, summarize it in the description
        so future readers do not have to reconstruct the outcome from comments.
      MD
      'Where do I discuss a ticket?' => <<~MD,
        ## Discussion example

        A useful discussion starts with the context that a reviewer needs. Describe
        the observed behavior, explain the expected result, and ask one clear
        question. Add a short Markdown list when several observations belong
        together. If a screenshot or document would clarify the issue, explain
        what it demonstrates and keep the relevant conclusion in the comment.

        Review the Activities, Comments, and Attachments tabs to understand their
        different purposes. Activity records help explain how the ticket changed;
        comments hold the conversation; attachments provide supporting material.
        This question is already answered, so preserve its completed status while
        browsing. A teammate should still be able to understand the answer after
        the item leaves the default open list. Record the final explanation where
        it can be found without reopening the discussion.
      MD
      'Remove the demo data when you are ready' => <<~MD,
        ## Cleanup preparation

        Treat this ticket as a plan, not an instruction to delete records during
        a product demonstration. First inventory the sample team, its members,
        tickets, sprint, repositories, and knowledge base. Distinguish disposable
        examples from anything a real teammate has already edited or adopted.
        Confirm who owns the cleanup and agree on a time when nobody needs the
        demo workspace for onboarding or recording.

        Document the intended order of operations and identify links that would
        stop working after sample content disappears. Preserve any useful guides
        before removing their original location. Review demo account access as a
        separate step from content cleanup. Do not assume that deleting a ticket
        also removes users, repositories, or their credentials. Ask the instance
        owner to resolve any uncertainty before carrying out the approved plan.
      MD
      'Review the system architecture walkthrough' => <<~MD,
        ## Architecture review

        Trace one ordinary browser request from its entry point to the application
        and storage components described in the guide. Explain the responsibility
        of each boundary in plain language, then follow a repository operation
        through its separate path. A new contributor should understand which
        component to inspect when a page works but a Git operation fails.

        Compare the diagram with the current development setup and flag any
        component name or relationship that no longer matches. Distinguish local
        development conveniences from requirements for a deployed installation.
        Add a troubleshooting example that starts with an observable symptom and
        narrows the investigation to a specific service. Keep the example small
        enough to follow without configuring an entire production environment.
        Link the relevant setup guide rather than duplicating its complete steps.
      MD
      'Validate the new developer onboarding steps' => <<~MD,
        ## Onboarding rehearsal

        Read the development guide as someone joining the project for the first
        time. Check the prerequisites, expected working directory, and command
        order before attempting the walkthrough. Separate setup steps from the
        commands used on every subsequent start. Explain what success looks like
        after each important stage, including the expected browser landing page.

        Identify assumptions that an experienced contributor might overlook,
        such as a running dependency or an already initialized repository. Record
        missing context without copying local credentials into the guide. Include
        one recovery path for a common startup problem and describe which output
        helps diagnose it. The final checklist should let another developer repeat
        the walkthrough independently and report the first failing step precisely.
        Keep platform-specific notes next to the commands they affect.
      MD
      'Prepare the deployment readiness checklist' => <<~MD,
        ## Deployment review

        Turn the deployment guide into a checklist that an operator can follow
        before a release. Group checks into preparation, rollout, verification,
        and recovery. For every stage, explain the expected outcome and who should
        confirm it. Include application availability, background processing, and
        repository access in the verification plan rather than treating a working
        homepage as proof that every service is healthy.

        Review configuration prerequisites and identify dependencies that must
        be available before starting the application. Reference the documented
        backup and recovery procedures without inventing commands or promising
        an automatic rollback. Add a place to record the deployed revision and
        the result of each check. The operator should know when to stop, gather
        diagnostic information, and ask for help instead of continuing blindly.
      MD
      'Review repository access examples' => <<~MD,
        ## Access review

        Build a small comparison of repository access for the team roles shown in
        the guide. Distinguish viewing a project from pushing changes or managing
        its settings. Use fictional users and sample repositories throughout the
        examples. Explain how namespace membership and repository visibility
        affect the scenario before discussing the expected result of an action.

        Walk through one allowed operation and one operation that should be
        rejected. Describe the visible outcome without exposing a real token,
        private key, or credential. Compare the examples with the current policy
        implementation and call out any claim that needs confirmation. Readers
        should understand where to request access and how to report an unexpected
        denial. Keep administrator-only operations clearly separated from the
        everyday workflow used by a developer on the team.
      MD
      'Document our sprint planning workflow' => <<~MD,
        ## Planning walkthrough

        Describe a planning session that starts with a small backlog and ends
        with an agreed sprint scope. Explain how the team reviews priorities,
        identifies dependencies, assigns owners, and decides what can reasonably
        fit in the time box. Use the sample tickets to make the discussion
        concrete, including one task that needs clarification before commitment.

        Show where the team can inspect the active sprint and review assigned
        work. Explain how status updates help the group follow progress between
        planning meetings. Include a short closing checklist for completed and
        unfinished items, and verify the documented behavior against the current
        sprint implementation. Avoid presenting an estimate as a delivery promise.
        The final guide should give a new teammate enough context to participate
        without needing a separate explanation of every term.
      MD
      'Add practical examples to the API guide' => <<~MD,
        ## Example design

        Choose one read operation from the API guide and explain its purpose,
        request shape, and expected response. Use a fictional namespace and
        repository so the example can be shared safely. Identify required
        parameters and explain which response fields a client actually needs.
        Keep the example focused on one outcome instead of combining unrelated
        operations into a large script.

        Add a companion failure example based on a documented validation or
        access rule. Explain how the caller can recognize the failure and decide
        what to correct before retrying. Check endpoint names and response fields
        against the current implementation rather than guessing their spelling.
        Separate illustrative values from values supplied by a real installation.
        A reader should be able to adapt the example without copying private
        data, credentials, or assumptions about a particular local machine.
      MD
    }.freeze

    REVIEW = <<~MD.freeze
      ## Review checklist

      Work through the scenario from the perspective of a teammate who has not
      seen this ticket before. Identify the starting page, the action to take,
      and the result that should be visible. Keep the steps in the order someone
      would actually perform them. Note any prerequisite that would otherwise
      make a correct example appear broken. Use the demo workspace for the
      walkthrough and preserve unrelated sample content for other reviewers.

      - Record what you checked and describe the visible result in a short comment.
      - Link supporting documentation or a related ticket when it provides useful context.
      - Explain any mismatch between the written instructions and the current interface.
      - Separate unresolved questions from changes that are ready for another review.

      ## Acceptance and handoff

      The outcome should be understandable without a live explanation from the
      author. A reviewer must be able to follow the scenario, recognize success,
      and identify the next step if something does not match. Preserve useful
      examples and make terminology consistent with the interface. Check that
      links still point to the intended resource after editing the text.

      Before marking this work complete, summarize the final decision, the checks
      performed, and any remaining limitation. Mention the teammate who should
      review the result and keep follow-up work in a separate, clearly described
      ticket. This leaves a useful record for future contributors and makes the
      handoff easier when the original author is unavailable.
    MD

    def self.expand(title:, introduction:)
      [introduction.strip, DETAILS.fetch(title).strip, REVIEW.strip].join("\n\n")
    end
  end
end
