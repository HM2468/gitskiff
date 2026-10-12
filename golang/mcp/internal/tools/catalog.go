package tools

import "net/http"

// Shared input fragments. Field descriptions (jsonschema tag) are what the
// model reads, so they name accepted values explicitly.

type RepoRef struct {
	Namespace string `json:"namespace" in:"path" jsonschema:"path of the user or team that owns the repository"`
	Repo      string `json:"repo" in:"path" jsonschema:"repository path"`
}

type TeamRef struct {
	Team string `json:"team" in:"path" jsonschema:"team namespace path"`
}

type Paging struct {
	Page    int `json:"page,omitempty" jsonschema:"page number, starting at 1"`
	PerPage int `json:"per_page,omitempty" jsonschema:"items per page, default 20, at most 100"`
}

type PullRef struct {
	RepoRef
	IID int `json:"iid" in:"path" jsonschema:"pull request number within the repository"`
}

type IssueRef struct {
	RepoRef
	Ident string `json:"ident" in:"path" jsonschema:"issue identifier, as shown in the repository issue list"`
}

type TicketRef struct {
	TeamRef
	Ident string `json:"ident" in:"path" jsonschema:"ticket identifier, e.g. PROJ-12"`
}

// Tool inputs.

type NoInput struct{}

type ListMyTicketsInput struct {
	Scope         string `json:"scope,omitempty" jsonschema:"involved (default), created, assigned or collaborating"`
	State         string `json:"state,omitempty" jsonschema:"filter by state category"`
	Search        string `json:"search,omitempty" jsonschema:"search text matched against ticket titles"`
	Sort          string `json:"sort,omitempty" jsonschema:"sort order"`
	RepoID        int    `json:"repo_id,omitempty" jsonschema:"only tickets of this repository id"`
	NamespacePath string `json:"namespace_path,omitempty" jsonschema:"only tickets of this team namespace"`
	Paging
}

type ListMyPullRequestsInput struct {
	Scope  string `json:"scope,omitempty" jsonschema:"created-by-me (default) or review-by-me"`
	Status string `json:"status,omitempty" jsonschema:"open (default), merged, closed or all"`
	Search string `json:"search,omitempty" jsonschema:"search text matched against titles"`
	Paging
}

type ListNamespacesInput struct {
	Kind string `json:"kind,omitempty" jsonschema:"user or team; omit for both"`
	Paging
}

type ListReposInput struct {
	Namespace  string `json:"namespace" in:"path" jsonschema:"path of the user or team"`
	Visibility string `json:"visibility,omitempty" jsonschema:"all (default), public or private"`
	Search     string `json:"search,omitempty" jsonschema:"search text matched against repository names"`
	Sort       string `json:"sort,omitempty" jsonschema:"name, created, updated or pushed"`
	Direction  string `json:"direction,omitempty" jsonschema:"asc or desc"`
	Paging
}

type GetRepoInput struct {
	RepoRef
	Ref string `json:"ref,omitempty" jsonschema:"branch, tag or commit; defaults to the default branch"`
}

type GetTreeInput struct {
	RepoRef
	Ref  string `json:"ref,omitempty" jsonschema:"branch, tag or commit; defaults to the default branch"`
	Path string `json:"path,omitempty" jsonschema:"directory path; omit for the repository root"`
}

type GetFileContentsInput struct {
	RepoRef
	Path string `json:"path" jsonschema:"file path within the repository"`
	Ref  string `json:"ref,omitempty" jsonschema:"branch, tag or commit; defaults to the default branch"`
}

type SearchFilesInput struct {
	RepoRef
	Q   string `json:"q" jsonschema:"file name or path fragment to search for"`
	Ref string `json:"ref,omitempty" jsonschema:"branch, tag or commit; defaults to the default branch"`
}

type ListBranchesInput struct {
	RepoRef
	Scope string `json:"scope,omitempty" jsonschema:"all (default), active or stale"`
	Q     string `json:"q,omitempty" jsonschema:"branch name filter"`
	Sort  string `json:"sort,omitempty" jsonschema:"updated_desc, updated_asc, name_asc or name_desc"`
	Paging
}

type ListTagsInput struct {
	RepoRef
	Q string `json:"q,omitempty" jsonschema:"tag name filter"`
	Paging
}

type ListCommitsInput struct {
	RepoRef
	Ref    string `json:"ref,omitempty" jsonschema:"branch, tag or commit to list history from; defaults to the default branch"`
	Path   string `json:"path,omitempty" jsonschema:"only commits touching this path"`
	Author string `json:"author,omitempty" jsonschema:"filter by author name or email"`
	Since  string `json:"since,omitempty" jsonschema:"only commits after this ISO 8601 date"`
	Until  string `json:"until,omitempty" jsonschema:"only commits before this ISO 8601 date"`
	Paging
}

type GetCommitInput struct {
	RepoRef
	SHA string `json:"sha" in:"path" jsonschema:"commit SHA"`
}

type CompareRefsInput struct {
	RepoRef
	Base     string `json:"base" jsonschema:"base branch, tag or commit"`
	Head     string `json:"head" jsonschema:"head branch, tag or commit"`
	Straight bool   `json:"straight,omitempty" jsonschema:"compare the two refs directly instead of from their merge base"`
}

type ListPullRequestsInput struct {
	RepoRef
	State     string `json:"state,omitempty" jsonschema:"open (default), closed, merged or all"`
	Author    string `json:"author,omitempty" jsonschema:"author username"`
	Reviewer  string `json:"reviewer,omitempty" jsonschema:"reviewer username"`
	Label     string `json:"label,omitempty" jsonschema:"label name"`
	Search    string `json:"search,omitempty" jsonschema:"search text matched against titles"`
	Sort      string `json:"sort,omitempty" jsonschema:"created (default) or updated"`
	Direction string `json:"direction,omitempty" jsonschema:"asc or desc (default)"`
	Paging
}

type PullPageInput struct {
	PullRef
	Paging
}

type CreatePullRequestInput struct {
	RepoRef
	Title              string `json:"title" jsonschema:"pull request title"`
	SourceBranch       string `json:"source_branch" jsonschema:"branch with the changes"`
	TargetBranch       string `json:"target_branch,omitempty" jsonschema:"branch to merge into; defaults to the default branch"`
	Body               string `json:"body,omitempty" jsonschema:"description in Markdown"`
	Draft              bool   `json:"draft,omitempty" jsonschema:"open as a draft"`
	PruneBranch        bool   `json:"prune_branch,omitempty" jsonschema:"delete the source branch after merging"`
	CloseRelatedTicket bool   `json:"close_related_ticket,omitempty" jsonschema:"close linked tickets after merging"`
	ReviewerIDs        []int  `json:"reviewer_ids,omitempty" jsonschema:"user ids of requested reviewers"`
	LabelIDs           []int  `json:"label_ids,omitempty" jsonschema:"label ids"`
}

type CommentOnPullRequestInput struct {
	PullRef
	Body      string `json:"body" jsonschema:"comment in Markdown"`
	ReplyToID int    `json:"reply_to_id,omitempty" jsonschema:"id of the comment to reply to"`
	Path      string `json:"path,omitempty" jsonschema:"file path for an inline diff comment; not combinable with reply_to_id"`
	NewLine   int    `json:"new_line,omitempty" jsonschema:"line in the new file version, for inline comments"`
	OldLine   int    `json:"old_line,omitempty" jsonschema:"line in the old file version, for inline comments on removed lines"`
}

type ReviewPullRequestInput struct {
	PullRef
	Event string `json:"event" jsonschema:"comment, approve or request_changes"`
	Body  string `json:"body,omitempty" jsonschema:"review summary in Markdown"`
}

type ListTeamTicketsInput struct {
	TeamRef
	Sub          string `json:"sub,omitempty" jsonschema:"all (default), my_tickets, assigned or created"`
	TicketTypeID int    `json:"ticket_type_id,omitempty" jsonschema:"filter by ticket type id (see list_ticket_types)"`
	AssigneeID   int    `json:"assignee_id,omitempty" jsonschema:"filter by assignee user id"`
	Priority     int    `json:"priority,omitempty" jsonschema:"filter by priority level (see list_ticket_priorities)"`
	StateID      int    `json:"state_id,omitempty" jsonschema:"filter by state id (see list_ticket_states)"`
	Q            string `json:"q,omitempty" jsonschema:"search text"`
	RepoID       int    `json:"repo_id,omitempty" jsonschema:"only tickets linked to this repository id"`
	Paging
}

type ListTicketStatesInput struct {
	TeamRef
	TicketTypeID int `json:"ticket_type_id,omitempty" jsonschema:"states of this ticket type only"`
}

// TicketFields are the writable ticket attributes shared by create and
// update. Pointers let an update send an explicit 0 / empty value.
type TicketFields struct {
	Description     *string        `json:"description,omitempty" jsonschema:"description in Markdown"`
	StateID         *int           `json:"state_id,omitempty" jsonschema:"state id (see list_ticket_states)"`
	PriorityLevel   *int           `json:"priority_level,omitempty" jsonschema:"priority level (see list_ticket_priorities)"`
	AssigneeID      *int           `json:"assignee_id,omitempty" jsonschema:"assignee user id; 0 unassigns"`
	CollaboratorIDs []int          `json:"collaborator_ids,omitempty" jsonschema:"collaborator user ids; replaces the current list"`
	SprintID        *int           `json:"sprint_id,omitempty" jsonschema:"sprint id"`
	FieldValues     map[string]any `json:"field_values,omitempty" jsonschema:"custom field values keyed by the field api key (cf_xxx or field_<id>) from list_ticket_types"`
}

type CreateTeamTicketInput struct {
	TeamRef
	Title        string `json:"title" jsonschema:"ticket title"`
	TicketTypeID int    `json:"ticket_type_id" jsonschema:"ticket type id (see list_ticket_types)"`
	ParentIdent  string `json:"parent_ident,omitempty" jsonschema:"identifier of the parent ticket, to create a sub-ticket"`
	TicketFields
}

type UpdateTeamTicketInput struct {
	TicketRef
	Title *string `json:"title,omitempty" jsonschema:"new title"`
	TicketFields
}

type ListRepoIssuesInput struct {
	RepoRef
	AssigneeID int    `json:"assignee_id,omitempty" jsonschema:"filter by assignee user id"`
	Priority   int    `json:"priority,omitempty" jsonschema:"filter by priority level"`
	StateID    int    `json:"state_id,omitempty" jsonschema:"filter by state id"`
	Q          string `json:"q,omitempty" jsonschema:"search text"`
	Paging
}

type CreateRepoIssueInput struct {
	RepoRef
	Title string `json:"title" jsonschema:"issue title"`
	TicketFields
}

type IssuePageInput struct {
	IssueRef
	Paging
}

type CommentOnIssueInput struct {
	IssueRef
	Body      string `json:"body" jsonschema:"comment in Markdown"`
	ReplyToID int    `json:"reply_to_id,omitempty" jsonschema:"id of the comment to reply to"`
}

type ListKBEntriesInput struct {
	TeamRef
	ParentID int    `json:"parent_id,omitempty" jsonschema:"folder id; omit for the top level"`
	Type     string `json:"type,omitempty" jsonschema:"folder, doc or attachment"`
	Paging
}

type SearchKBInput struct {
	TeamRef
	Q string `json:"q" jsonschema:"search text"`
	Paging
}

type GetKBDocInput struct {
	TeamRef
	ID int `json:"id" in:"path" jsonschema:"knowledge base document id"`
}

const (
	repoBase   = "/namespaces/{namespace}/repos/{repo}"
	pullBase   = repoBase + "/pulls/{iid}"
	issueBase  = repoBase + "/issues/{ident}"
	teamBase   = "/teams/{team}"
	ticketBase = teamBase + "/tickets/{ident}"

	get   = http.MethodGet
	post  = http.MethodPost
	patch = http.MethodPatch
)

// catalog lists every tool. Delete operations are deliberately absent: an
// agent acting on a user's behalf should not destroy data.
func catalog() []entry {
	return []entry{
		// User
		tool[NoInput](Spec{Name: "get_me", Title: "Get current user", Method: get, Path: "/user", Scope: "user:read",
			Description: "Returns the profile of the user the access token belongs to."}),
		tool[ListMyTicketsInput](Spec{Name: "list_my_tickets", Title: "List my tickets", Method: get, Path: "/user/tickets", Scope: "ticket:read",
			Description: "Lists tickets across all teams that involve the current user."}),
		tool[ListMyPullRequestsInput](Spec{Name: "list_my_pull_requests", Title: "List my pull requests", Method: get, Path: "/user/pull_requests", Scope: "pull_request:read",
			Description: "Lists pull requests the current user created or is asked to review, across all repositories."}),
		tool[ListNamespacesInput](Spec{Name: "list_namespaces", Title: "List namespaces", Method: get, Path: "/namespaces", Scope: "user:read",
			Description: "Lists the user and team namespaces the current user can access. Namespace paths are the first segment of repository paths."}),

		// Repositories
		tool[ListReposInput](Spec{Name: "list_repos", Title: "List repositories", Method: get, Path: "/namespaces/{namespace}/repos", Scope: "repo:read",
			Description: "Lists repositories of a user or team namespace."}),
		tool[GetRepoInput](Spec{Name: "get_repo", Title: "Get repository", Method: get, Path: repoBase, Scope: "repo:read",
			Description: "Returns repository details, including the default branch."}),
		tool[GetTreeInput](Spec{Name: "get_tree", Title: "List directory", Method: get, Path: repoBase + "/tree", Scope: "repo:read",
			Description: "Lists the files and directories at a path of the repository."}),
		tool[GetFileContentsInput](Spec{Name: "get_file_contents", Title: "Read file", Method: get, Path: repoBase + "/contents", Scope: "repo:read",
			Description: "Returns the contents of a file in the repository."}),
		tool[SearchFilesInput](Spec{Name: "search_files", Title: "Search files", Method: get, Path: repoBase + "/files/search", Scope: "repo:read",
			Description: "Finds files whose path matches the query."}),
		tool[ListBranchesInput](Spec{Name: "list_branches", Title: "List branches", Method: get, Path: repoBase + "/branches", Scope: "repo:read",
			Description: "Lists branches of the repository."}),
		tool[ListTagsInput](Spec{Name: "list_tags", Title: "List tags", Method: get, Path: repoBase + "/tags", Scope: "repo:read",
			Description: "Lists tags of the repository."}),
		tool[ListCommitsInput](Spec{Name: "list_commits", Title: "List commits", Method: get, Path: repoBase + "/commits", Scope: "repo:read",
			Description: "Lists commit history, newest first."}),
		tool[GetCommitInput](Spec{Name: "get_commit", Title: "Get commit", Method: get, Path: repoBase + "/commits/{sha}", Scope: "repo:read",
			Description: "Returns a commit with its changed files and diff."}),
		tool[CompareRefsInput](Spec{Name: "compare_refs", Title: "Compare refs", Method: get, Path: repoBase + "/compare", Scope: "repo:read",
			Description: "Compares two branches, tags or commits and returns the commits and diff between them."}),

		// Pull requests
		tool[ListPullRequestsInput](Spec{Name: "list_pull_requests", Title: "List pull requests", Method: get, Path: repoBase + "/pulls", Scope: "pull_request:read",
			Description: "Lists pull requests of the repository."}),
		tool[PullRef](Spec{Name: "get_pull_request", Title: "Get pull request", Method: get, Path: pullBase, Scope: "pull_request:read",
			Description: "Returns a pull request with its description, state, branches and reviewers."}),
		tool[PullPageInput](Spec{Name: "get_pull_request_files", Title: "Get pull request files", Method: get, Path: pullBase + "/files", Scope: "pull_request:read",
			Description: "Returns the files a pull request changes, with their diffs."}),
		tool[PullPageInput](Spec{Name: "list_pull_request_commits", Title: "List pull request commits", Method: get, Path: pullBase + "/commits", Scope: "pull_request:read",
			Description: "Lists the commits of a pull request."}),
		tool[PullPageInput](Spec{Name: "list_pull_request_comments", Title: "List pull request comments", Method: get, Path: pullBase + "/comments", Scope: "pull_request:read",
			Description: "Lists the comments of a pull request, including inline diff comments."}),
		tool[CreatePullRequestInput](Spec{Name: "create_pull_request", Title: "Create pull request", Method: post, Path: repoBase + "/pulls", Scope: "pull_request:write",
			Description: "Opens a pull request from an existing branch."}),
		tool[CommentOnPullRequestInput](Spec{Name: "comment_on_pull_request", Title: "Comment on pull request", Method: post, Path: pullBase + "/comments", Scope: "pull_request:write",
			Description: "Adds a comment to a pull request: a general comment, a reply, or an inline comment on a diff line (path plus new_line or old_line)."}),
		tool[ReviewPullRequestInput](Spec{Name: "review_pull_request", Title: "Review pull request", Method: post, Path: pullBase + "/reviews", Scope: "pull_request:write",
			Description: "Submits a review on a pull request: comment, approve or request changes."}),

		// Team tickets
		tool[ListTeamTicketsInput](Spec{Name: "list_team_tickets", Title: "List team tickets", Method: get, Path: teamBase + "/tickets", Scope: "ticket:read",
			Description: "Lists tickets of a team."}),
		tool[TicketRef](Spec{Name: "get_team_ticket", Title: "Get team ticket", Method: get, Path: ticketBase, Scope: "ticket:read",
			Description: "Returns a team ticket with its description and field values."}),
		tool[TeamRef](Spec{Name: "list_ticket_types", Title: "List ticket types", Method: get, Path: teamBase + "/ticket_types", Scope: "ticket:read",
			Description: "Lists the ticket types of a team and their custom fields; needed to create tickets."}),
		tool[ListTicketStatesInput](Spec{Name: "list_ticket_states", Title: "List ticket states", Method: get, Path: teamBase + "/ticket_states", Scope: "ticket:read",
			Description: "Lists the ticket states of a team."}),
		tool[TeamRef](Spec{Name: "list_ticket_priorities", Title: "List ticket priorities", Method: get, Path: teamBase + "/ticket_priorities", Scope: "ticket:read",
			Description: "Lists the ticket priority levels of a team."}),
		tool[CreateTeamTicketInput](Spec{Name: "create_team_ticket", Title: "Create team ticket", Method: post, Path: teamBase + "/tickets", Scope: "ticket:write",
			Description: "Creates a ticket in a team. Look up ticket_type_id with list_ticket_types first."}),
		tool[UpdateTeamTicketInput](Spec{Name: "update_team_ticket", Title: "Update team ticket", Method: patch, Path: ticketBase, Scope: "ticket:write",
			Description: "Updates a team ticket; only the given fields change."}),

		// Repository issues
		tool[ListRepoIssuesInput](Spec{Name: "list_repo_issues", Title: "List repository issues", Method: get, Path: repoBase + "/issues", Scope: "ticket:read",
			Description: "Lists issues of a repository."}),
		tool[IssueRef](Spec{Name: "get_repo_issue", Title: "Get repository issue", Method: get, Path: issueBase, Scope: "ticket:read",
			Description: "Returns a repository issue with its description."}),
		tool[IssuePageInput](Spec{Name: "list_issue_comments", Title: "List issue comments", Method: get, Path: issueBase + "/comments", Scope: "ticket:read",
			Description: "Lists the comments of a repository issue."}),
		tool[CreateRepoIssueInput](Spec{Name: "create_repo_issue", Title: "Create repository issue", Method: post, Path: repoBase + "/issues", Scope: "ticket:write",
			Description: "Creates an issue in a repository."}),
		tool[CommentOnIssueInput](Spec{Name: "comment_on_issue", Title: "Comment on issue", Method: post, Path: issueBase + "/comments", Scope: "ticket:write",
			Description: "Adds a comment to a repository issue."}),

		// Team knowledge base
		tool[ListKBEntriesInput](Spec{Name: "list_kb_entries", Title: "List knowledge base entries", Method: get, Path: teamBase + "/kb/entries", Scope: "team:read",
			Description: "Lists folders, documents and attachments of a team knowledge base folder."}),
		tool[SearchKBInput](Spec{Name: "search_kb", Title: "Search knowledge base", Method: get, Path: teamBase + "/kb/search", Scope: "team:read",
			Description: "Searches the documents of a team knowledge base."}),
		tool[GetKBDocInput](Spec{Name: "get_kb_doc", Title: "Read knowledge base document", Method: get, Path: teamBase + "/kb/docs/{id}", Scope: "team:read",
			Description: "Returns a knowledge base document with its Markdown content."}),
	}
}
