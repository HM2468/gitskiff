package auth

import (
	"regexp"
	"strconv"
	"strings"

	"gitgate/internal/gate"
	"google.golang.org/grpc/status"
)

const (
	virtualRepoPrefix = "#{REPO-PATH}/"
	virtualRemoteIP   = "#{REPO-SERVER}"
)

var (
	numBlock       = "(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])"
	ipRegexPattern = gate.StrCat(numBlock, "\\.", numBlock, "\\.", numBlock, "\\.", numBlock)
)

// Wrapper filters sensitive information out of error messages before
// they are sent to git clients: absolute repository paths are replaced
// with a virtual prefix, backend host:port addresses are masked, and
// the request session id is appended for support correlation.
type Wrapper struct {
	repoPrefix string
	session    string
	serverPort int
	ipWithPort *regexp.Regexp
}

// NewWrapper creates a Wrapper. repoPrefix is the absolute repositories
// path to mask, serverPort the gRPC port appended to masked addresses,
// session the request session id added to every message.
func NewWrapper(repoPrefix string, session string, serverPort int) *Wrapper {
	ipWithPort := regexp.MustCompile(gate.StrCat(ipRegexPattern, ":", strconv.Itoa(serverPort)))
	return &Wrapper{
		repoPrefix: repoPrefix,
		session:    session,
		serverPort: serverPort,
		ipWithPort: ipWithPort,
	}
}

// Sanitize removes sensitive content from an error message (absolute
// repo paths, backend IP:port) and prefixes the session id.
func (w *Wrapper) Sanitize(err error) string {
	msg := status.Convert(err).Message()
	return w.sanitizeMsg(msg)
}

func (w *Wrapper) sanitizeMsg(msg string) string {
	// mask the absolute repo path
	msg = strings.ReplaceAll(msg, w.repoPrefix, virtualRepoPrefix)

	// mask backend ipv4 addresses with the grpc port
	msg = w.ipWithPort.ReplaceAllString(msg, virtualRemoteIP)

	return gate.StrCat("[session-", w.session, "] ", strings.TrimSpace(msg))
}
