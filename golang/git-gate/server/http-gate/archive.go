package main

import (
	"context"
	"errors"
	"net/http"
	"strings"
	"time"

	"gitgate/internal/gate"
	"gitgate/internal/proxy"
	"gitskiff.dev/gitaly/v15/proto/go/gitalypb"
	"gitskiff.dev/gitaly/v15/streamio"
	"google.golang.org/grpc"
)

// archiveVars describes one archive download: revision, format and
// the resulting package prefix.
type archiveVars struct {
	Revision    []byte                            // resolved revision
	Prefix      string                            // archive package name
	Format      gitalypb.GetArchiveRequest_Format // ZIP, TAR, TAR_GZ, TAR_BZ2
	Type        string                            // extension as requested (".zip", ...)
	Dir         string                            // only archive this subdirectory
	ContentType string
}

// archiveFormats maps archive extensions to gitaly formats and content
// types.
var archiveFormats = map[string]struct {
	Format      gitalypb.GetArchiveRequest_Format
	ContentType string
}{
	".zip":     {gitalypb.GetArchiveRequest_ZIP, "application/zip"},
	".tar.gz":  {gitalypb.GetArchiveRequest_TAR_GZ, "application/x-compressed-tar"},
	".tar.bz2": {gitalypb.GetArchiveRequest_TAR_BZ2, "application/x-bzip-compressed-tar"},
	".tar":     {gitalypb.GetArchiveRequest_TAR, "application/x-tar"},
}

// parseRevision splits "<revision><.ext>" into revision + format,
// defaulting to zip.
func (archive *archiveVars) parseRevision(revisionWithFormat string) {
	for ext, f := range archiveFormats {
		if strings.HasSuffix(revisionWithFormat, ext) {
			archive.Format = f.Format
			archive.Type = ext
			archive.Revision = []byte(strings.TrimSuffix(revisionWithFormat, ext))
			archive.ContentType = f.ContentType
			return
		}
	}
	archive.Format = gitalypb.GetArchiveRequest_ZIP
	archive.Revision = []byte(revisionWithFormat)
	archive.ContentType = "application/zip"
}

// buildPrefix derives the archive package name, e.g.
// "repo-main-subdir".
func (archive *archiveVars) buildPrefix(path string) {
	prefix := gate.StrCat(path, "-", string(archive.Revision))
	if len(archive.Dir) > 0 {
		prefix = gate.StrCat(prefix, "-", archive.Dir)
	}
	parts := strings.Split(prefix, "/")
	if parts[len(parts)-1] == "" {
		parts = parts[:len(parts)-1]
	}
	archive.Prefix = strings.Join(parts, "-")
}

// findCommit resolves the archive revision to a commit.
func findCommit(ctx context.Context, repo *gitalypb.Repository, conn *grpc.ClientConn, revision []byte) (*gitalypb.GitCommit, error) {
	commitClient := gitalypb.NewCommitServiceClient(conn)
	res, err := commitClient.FindCommit(ctx, &gitalypb.FindCommitRequest{
		Repository: repo,
		Revision:   revision,
	})
	if err != nil {
		return nil, err
	}
	if res.Commit == nil {
		return nil, errors.New("FindCommit: empty commit")
	}
	return res.Commit, nil
}

// transferArchive resolves the revision and streams the archive from
// gitaly to the client.
func (app *App) transferArchive(w http.ResponseWriter, r *http.Request, transport *TransportContext) {
	logMsg := transport.LogMsg

	ctx, cancel := context.WithTimeout(context.Background(), config.GRPC.Timeout)
	defer cancel()
	conn, err := app.dialGRPC(ctx, transport)
	if err != nil {
		failRequest(w, logMsg, transport, gate.StrCat("Get grpc conn error: ", err.Error()), http.StatusInternalServerError)
		return
	}
	repo := transport.repository()
	begin := time.Now().UnixNano()

	commit, err := findCommit(ctx, repo, conn, transport.Archive.Revision)
	if err != nil {
		failRequest(w, logMsg, transport, gate.StrCat("Grpc FindCommit error: ", err.Error()), http.StatusInternalServerError)
		return
	}

	repoClient := gitalypb.NewRepositoryServiceClient(conn)
	archiveStream, err := repoClient.GetArchive(ctx, &gitalypb.GetArchiveRequest{
		Repository: repo,
		CommitId:   commit.Id,
		Format:     transport.Archive.Format,
		Prefix:     transport.Archive.Prefix,
		Path:       []byte(transport.Archive.Dir),
	})
	if err != nil {
		failRequest(w, logMsg, transport, gate.StrCat("Grpc GetArchive error: ", err.Error()), http.StatusInternalServerError)
		return
	}

	out := streamio.NewReader(func() ([]byte, error) {
		resp, err := archiveStream.Recv()
		return resp.GetData(), err
	})

	w.Header().Del("Content-Length")
	w.Header().Set("Content-Type", transport.Archive.ContentType)
	w.Header().Set("Content-Disposition", gate.StrCat("attachment; filename=\"", transport.Archive.Prefix, transport.Archive.Type, "\""))
	w.Header().Set("Content-Transfer-Encoding", "binary")
	w.Header().Set("Cache-Control", "private")

	written, err := proxy.CopyTo(w, out)
	if err != nil {
		failRequest(w, logMsg, transport, gate.StrCat("Grpc archive io copy error: ", err.Error()), http.StatusInternalServerError)
		return
	}

	logMsg.ResBytes = written
	logMsg.ResponseCode = http.StatusOK
	logMsg.ProcessingTime = (time.Now().UnixNano() - begin) / 1000000
	logger.AccessWithFormat(logMsg)
}
