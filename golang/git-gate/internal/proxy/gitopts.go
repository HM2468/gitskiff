package proxy

// FilterBool renders a bool as the "1"/"0" string expected by gitaly.
func FilterBool(b bool) string {
	if b {
		return "1"
	}
	return "0"
}

// HiddenRefsPull lists refs hidden from every clone/fetch request.
var HiddenRefsPull = []string{
	"transfer.hideRefs=refs/lightweight/",
	"transfer.hideRefs=refs/fetches/",
}

// HiddenRefsPush lists refs additionally hidden from push requests
// (GitLab-style internal refs).
var HiddenRefsPush = []string{
	"transfer.hideRefs=refs/environments/",
	"transfer.hideRefs=refs/pipelines/",
	"transfer.hideRefs=refs/keep-around/",
	"transfer.hideRefs=refs/merge-requests/",
	"transfer.hideRefs=refs/for/",
	"transfer.hideRefs=refs/pull/",
}

// AppendHiddenRefs appends "transfer.hideRefs=<ref>" options for each
// per-request hidden ref to opts and returns the extended slice.
func AppendHiddenRefs(opts []string, hiddenRefs []string) []string {
	for _, ref := range hiddenRefs {
		opts = append(opts, "transfer.hideRefs="+ref)
	}
	return opts
}
