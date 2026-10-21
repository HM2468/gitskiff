// Package transfer implements the server side of the git-lfs pure-SSH
// transfer protocol ("git-lfs-transfer", git-lfs 3.0+): pkt-line framed
// batch / put-object / verify-object / get-object commands over a single
// bidirectional stream.
//
// Spec: https://github.com/git-lfs/git-lfs/blob/main/docs/proposals/ssh_adapter.md
package transfer

import (
	"context"
	"fmt"
	"io"
	"regexp"
	"strconv"
	"strings"

	"github.com/cockroachdb/errors"

	"gitskiff.dev/lfsd/internal/logx"
)

// Operation is the direction a session was opened for. Access is authorized
// per operation, so a session only accepts the commands of its direction.
type Operation string

const (
	OperationUpload   Operation = "upload"
	OperationDownload Operation = "download"
)

// Action tells the client what to do with one object of a batch.
type Action string

const (
	ActionUpload   Action = "upload"
	ActionDownload Action = "download"
	ActionNoop     Action = "noop"
)

const (
	statusOK                  = 200
	statusBadRequest          = 400
	statusForbidden           = 403
	statusNotFound            = 404
	statusInternalServerError = 500
	statusNotImplemented      = 501
)

var oidPattern = regexp.MustCompile(`^[0-9a-f]{64}$`)

// Object is one "<oid> <size>" line of a batch request.
type Object struct {
	OID  string
	Size int64
}

// Error is a store failure reported to the client with the given status.
// Any other error is logged and reported as 500.
type Error struct {
	Status  int
	Message string
}

func (e *Error) Error() string { return fmt.Sprintf("%d: %s", e.Status, e.Message) }

// NewError builds an *Error.
func NewError(status int, format string, args ...any) *Error {
	return &Error{Status: status, Message: fmt.Sprintf(format, args...)}
}

// Store is the object storage of one repository.
type Store interface {
	// Batch decides the action for every object, in request order.
	Batch(ctx context.Context, op Operation, objects []Object) ([]Action, error)
	// Put stores an object. r yields exactly the bytes the client sent; the
	// store must check them against oid and size.
	Put(ctx context.Context, oid string, size int64, r io.Reader) error
	// Verify confirms an uploaded object is stored with the given size.
	Verify(ctx context.Context, oid string, size int64) error
	// Get opens a stored object and returns its size.
	Get(ctx context.Context, oid string) (io.ReadCloser, int64, error)
}

// Serve runs the protocol on rw until the client quits or the stream ends.
func Serve(ctx context.Context, logger *logx.Logger, rw io.ReadWriter, op Operation, store Store) error {
	s := &session{ctx: ctx, logger: logger, pl: newPktline(rw, rw), op: op, store: store}
	return s.run()
}

type session struct {
	ctx    context.Context
	logger *logx.Logger
	pl     *pktline
	op     Operation
	store  Store
}

func (s *session) run() error {
	// Capability advertisement. Locking is not supported, so it is not
	// advertised; clients then skip lock verification on push.
	if err := s.pl.writeText("version=1"); err != nil {
		return err
	}
	if err := s.pl.writeFlush(); err != nil {
		return err
	}
	if err := s.pl.flush(); err != nil {
		return err
	}

	for {
		line, kind, err := s.pl.readText()
		if errors.Is(err, io.EOF) {
			return nil
		}
		if err != nil {
			return err
		}
		if kind != packetData {
			return errUnexpectedPacket
		}
		command, arg, _ := strings.Cut(line, " ")
		quit, err := s.dispatch(command, arg)
		if err != nil {
			return errors.Wrapf(err, "command %q", command)
		}
		if err := s.pl.flush(); err != nil {
			return err
		}
		if quit {
			return nil
		}
	}
}

// dispatch handles one command. A returned error means the stream is out of
// sync (or gone) and the session must end; request-level failures are
// written to the client as a status instead.
func (s *session) dispatch(command, arg string) (quit bool, err error) {
	switch command {
	case "version":
		if _, err := s.pl.readList(packetFlush); err != nil {
			return false, err
		}
		if arg != "1" {
			return false, s.writeError(statusBadRequest, "unsupported version "+arg)
		}
		return false, s.writeStatus(statusOK)
	case "batch":
		return false, s.batch()
	case "put-object":
		return false, s.putObject(arg)
	case "verify-object":
		return false, s.verifyObject(arg)
	case "get-object":
		return false, s.getObject(arg)
	case "list-lock":
		// No locks exist: an empty, successful listing
		if _, err := s.pl.readList(packetFlush); err != nil {
			return false, err
		}
		return false, s.writeStatus(statusOK)
	case "lock", "unlock":
		if _, err := s.pl.readList(packetFlush); err != nil {
			return false, err
		}
		return false, s.writeError(statusNotImplemented, "file locking is not supported")
	case "quit":
		if _, err := s.pl.readList(packetFlush); err != nil {
			return false, err
		}
		return true, s.writeStatus(statusOK)
	default:
		if err := s.skipRequest(); err != nil {
			return false, err
		}
		return false, s.writeError(statusBadRequest, "unknown command "+command)
	}
}

func (s *session) batch() error {
	rawArgs, end, err := s.pl.readArgs()
	if err != nil {
		return err
	}
	var lines []string
	if end == packetDelim {
		if lines, err = s.pl.readList(packetFlush); err != nil {
			return err
		}
	}
	args := parseArgs(rawArgs)
	if algo := args["hash-algo"]; algo != "" && algo != "sha256" {
		return s.writeError(statusBadRequest, "unsupported hash algorithm "+algo)
	}

	objects := make([]Object, 0, len(lines))
	for _, line := range lines {
		oid, rawSize, _ := strings.Cut(line, " ")
		size, err := strconv.ParseInt(rawSize, 10, 64)
		if !oidPattern.MatchString(oid) || err != nil || size < 0 {
			return s.writeError(statusBadRequest, fmt.Sprintf("invalid object %q", line))
		}
		objects = append(objects, Object{OID: oid, Size: size})
	}

	actions, err := s.store.Batch(s.ctx, s.op, objects)
	if err != nil {
		return s.writeStoreError("batch", err)
	}
	if err := s.pl.writeText("status 200"); err != nil {
		return err
	}
	if err := s.pl.writeText("hash-algo=sha256"); err != nil {
		return err
	}
	if err := s.pl.writeDelim(); err != nil {
		return err
	}
	for i, o := range objects {
		if err := s.pl.writeText(fmt.Sprintf("%s %d %s", o.OID, o.Size, actions[i])); err != nil {
			return err
		}
	}
	return s.pl.writeFlush()
}

func (s *session) putObject(oid string) error {
	rawArgs, end, err := s.pl.readArgs()
	if err != nil {
		return err
	}
	data := &dataReader{pl: s.pl, done: end == packetFlush}

	size, sizeErr := sizeArg(rawArgs)
	var putErr error
	switch {
	case s.op != OperationUpload:
		putErr = NewError(statusForbidden, "put-object is only allowed in upload sessions")
	case !oidPattern.MatchString(oid):
		putErr = NewError(statusBadRequest, "invalid oid %q", oid)
	case sizeErr != nil:
		putErr = sizeErr
	default:
		putErr = s.store.Put(s.ctx, oid, size, data)
	}
	if err := data.drain(); err != nil {
		return err
	}
	if putErr != nil {
		return s.writeStoreError("put-object", putErr)
	}
	return s.writeStatus(statusOK)
}

func (s *session) verifyObject(oid string) error {
	rawArgs, err := s.pl.readList(packetFlush)
	if err != nil {
		return err
	}
	if s.op != OperationUpload {
		return s.writeError(statusForbidden, "verify-object is only allowed in upload sessions")
	}
	if !oidPattern.MatchString(oid) {
		return s.writeError(statusBadRequest, fmt.Sprintf("invalid oid %q", oid))
	}
	size, err := sizeArg(rawArgs)
	if err != nil {
		return s.writeStoreError("verify-object", err)
	}
	if err := s.store.Verify(s.ctx, oid, size); err != nil {
		return s.writeStoreError("verify-object", err)
	}
	return s.writeStatus(statusOK)
}

func (s *session) getObject(oid string) error {
	if _, err := s.pl.readList(packetFlush); err != nil {
		return err
	}
	if s.op != OperationDownload {
		return s.writeError(statusForbidden, "get-object is only allowed in download sessions")
	}
	if !oidPattern.MatchString(oid) {
		return s.writeError(statusBadRequest, fmt.Sprintf("invalid oid %q", oid))
	}
	rc, size, err := s.store.Get(s.ctx, oid)
	if err != nil {
		return s.writeStoreError("get-object", err)
	}
	defer func() { _ = rc.Close() }()

	if err := s.pl.writeText("status 200"); err != nil {
		return err
	}
	if err := s.pl.writeText(fmt.Sprintf("size=%d", size)); err != nil {
		return err
	}
	if err := s.pl.writeDelim(); err != nil {
		return err
	}
	// The status line is already out, so a short read cannot be reported:
	// end the session and let the client's hash check reject the object.
	n, err := io.Copy(s.pl, rc)
	if err != nil {
		return errors.Wrapf(err, "stream object %s", oid)
	}
	if n != size {
		return errors.Newf("object %s: streamed %d of %d bytes", oid, n, size)
	}
	return s.pl.writeFlush()
}

// skipRequest discards an unknown command's arguments and data.
func (s *session) skipRequest() error {
	_, end, err := s.pl.readArgs()
	if err != nil || end == packetFlush {
		return err
	}
	return (&dataReader{pl: s.pl}).drain()
}

func (s *session) writeStatus(code int) error {
	if err := s.pl.writeText(fmt.Sprintf("status %d", code)); err != nil {
		return err
	}
	return s.pl.writeFlush()
}

// writeError sends a failure status with its message after a delim, the
// shape every client response reader (lines and data alike) accepts.
func (s *session) writeError(code int, message string) error {
	if err := s.pl.writeText(fmt.Sprintf("status %d", code)); err != nil {
		return err
	}
	if err := s.pl.writeDelim(); err != nil {
		return err
	}
	if err := s.pl.writeText(message); err != nil {
		return err
	}
	return s.pl.writeFlush()
}

func (s *session) writeStoreError(command string, err error) error {
	var e *Error
	if errors.As(err, &e) {
		return s.writeError(e.Status, e.Message)
	}
	s.logger.ErrorContext(s.ctx, "Transfer command failed", "command", command, "error", err)
	return s.writeError(statusInternalServerError, "internal error")
}

func parseArgs(lines []string) map[string]string {
	args := make(map[string]string, len(lines))
	for _, line := range lines {
		if k, v, ok := strings.Cut(line, "="); ok {
			args[k] = v
		}
	}
	return args
}

func sizeArg(lines []string) (int64, error) {
	raw, ok := parseArgs(lines)["size"]
	if !ok {
		return 0, NewError(statusBadRequest, "missing size argument")
	}
	size, err := strconv.ParseInt(raw, 10, 64)
	if err != nil || size < 0 {
		return 0, NewError(statusBadRequest, "invalid size %q", raw)
	}
	return size, nil
}
